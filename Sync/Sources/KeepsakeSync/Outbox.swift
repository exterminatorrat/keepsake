import Foundation

/// What still has to reach the server, kept on disk so it survives the app closing.
///
/// - The bookmark into the phone's saved history moves in the same step that adds a location here,
///   so nothing is skipped or lost if the app dies in between.
/// - Every row belongs to one account. Signing out closes that account's part of the history;
///   the next account starts after it.
/// - A location is removed only when the server has answered for it.
public actor Outbox {
    struct Segment: Equatable {
        let id: Int64
        let account: UUID
        let next: Int64
        let end: Int64?
    }

    struct Command: Equatable {
        enum Action: Equatable {
            case sharing(group: UUID, on: Bool, at: Date)
            case deleteHistory(from: Date?, to: Date)
        }
        let id: Int64
        let action: Action
    }

    struct Summary: Equatable {
        var waiting = 0
        var oldest: Date?
        var setAside = 0
        var lastConfirmed: Date?
    }

    private let database: Database
    /// Changes with every switch, so an older answer about the groups can't undo a newer choice.
    private(set) var sharingRevision = 0

    init(path: String) throws {
        database = try Database(path: path)
        try Self.prepare(database)
    }

    /// Opens the queue. A damaged file is moved aside and replaced, because a queue that can't open
    /// would stop sharing for good. The phone's own history is stored elsewhere and isn't touched.
    public static func open(at file: URL) throws -> Outbox {
        do {
            return try Outbox(path: file.path)
        } catch let error as DatabaseError where error.isCorrupt {
            let manager = FileManager.default
            for suffix in ["", "-wal", "-shm"] {
                let damaged = file.path + ".damaged" + suffix
                try? manager.removeItem(atPath: damaged)
                try? manager.moveItem(atPath: file.path + suffix, toPath: damaged)
            }
            return try Outbox(path: file.path)
        }
    }

    private static func prepare(_ database: Database) throws {
        try database.run("PRAGMA journal_mode = WAL")
        // A switch turned off must still be off after a sudden power loss.
        try database.run("PRAGMA synchronous = FULL")
        try database.run("PRAGMA secure_delete = ON")
        let version = try database.run("PRAGMA user_version").first?.integer(0) ?? 0
        guard version == 0 else {
            // Reading a table proves that the file is really a queue.
            try database.run("SELECT count(*) FROM segments")
            return
        }
        try database.transaction {
            for sql in [
                """
                CREATE TABLE segments(id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT NOT NULL,
                  next INTEGER NOT NULL, end INTEGER)
                """,
                "CREATE UNIQUE INDEX one_open_segment ON segments((1)) WHERE end IS NULL",
                "CREATE TABLE accounts(account TEXT PRIMARY KEY, groups_known INTEGER NOT NULL DEFAULT 0, last_confirmed REAL)",
                "CREATE TABLE cleared(id INTEGER PRIMARY KEY CHECK (id = 1), through INTEGER NOT NULL)",
                """
                CREATE TABLE points(account TEXT NOT NULL, id TEXT NOT NULL, sequence INTEGER NOT NULL,
                  observed_at REAL NOT NULL, body BLOB NOT NULL, not_before REAL NOT NULL DEFAULT 0,
                  set_aside INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(account, id))
                """,
                "CREATE INDEX points_newest ON points(account, set_aside, observed_at DESC, sequence DESC)",
                "CREATE TABLE sharing(account TEXT NOT NULL, group_id TEXT NOT NULL, since REAL NOT NULL, until REAL)",
                "CREATE UNIQUE INDEX one_open_sharing ON sharing(account, group_id) WHERE until IS NULL",
                """
                CREATE TABLE commands(id INTEGER PRIMARY KEY AUTOINCREMENT, account TEXT NOT NULL,
                  group_id TEXT, turn_on INTEGER, from_time REAL, at_time REAL NOT NULL)
                """,
                "CREATE TABLE cache(account TEXT NOT NULL, key TEXT NOT NULL, body BLOB NOT NULL, PRIMARY KEY(account, key))",
                "PRAGMA user_version = 1"
            ] { try database.run(sql) }
        }
    }

    // MARK: Accounts

    func currentAccount() throws -> UUID? {
        try database.run("SELECT account FROM segments WHERE end IS NULL").first?.id(0)
    }

    /// Safe to call on every launch. Locations recorded before the sign-in belong to nobody here.
    func signIn(_ account: UUID, feed: FeedState) throws {
        try database.transaction {
            guard try currentAccount() != account else { return }
            try closeOpenSegment(at: feed.lastSequence)
            try database.run("INSERT OR IGNORE INTO accounts(account) VALUES (?)", [.id(account)])
            // What this account shares may have changed while it was signed out here.
            try database.run("UPDATE accounts SET groups_known = 0 WHERE account = ?", [.id(account)])
            try database.run("INSERT INTO segments(account, next) VALUES (?, ?)", [.id(account), .integer(feed.lastSequence)])
            try database.run("INSERT INTO cleared VALUES (1, ?) ON CONFLICT(id) DO UPDATE SET through = excluded.through",
                [.integer(feed.clearedThrough)])
        }
    }

    /// Whatever is still waiting stays, and goes out only if the same account signs in again.
    func signOut(feed: FeedState) throws {
        try database.transaction {
            guard let account = try currentAccount() else { return }
            try closeOpenSegment(at: feed.lastSequence)
            try database.run("DELETE FROM cache WHERE account = ?", [.id(account)])
        }
    }

    private func closeOpenSegment(at sequence: Int64) throws {
        try database.run("UPDATE segments SET end = max(next, ?) WHERE end IS NULL", [.integer(sequence)])
    }

    // MARK: Taking in saved locations

    /// The parts of the phone's history that belong to this account and haven't been read yet.
    func segments(of account: UUID) throws -> [Segment] {
        try database.run("SELECT id, next, end FROM segments WHERE account = ? ORDER BY id", [.id(account)]).map {
            Segment(id: $0.integer(0)!, account: account, next: $0.integer(1)!, end: $0.integer(2))
        }
    }

    /// Adds one page and moves the bookmark. Returns false when this part of the history is finished for now.
    func take(_ page: [SavedPoint], for segment: Segment) throws -> Bool {
        try database.transaction {
            // Someone else may have moved the bookmark while the page was being read.
            guard let current = try segments(of: segment.account).first(where: { $0.id == segment.id }),
                  current.next == segment.next else { return true }
            let mine = page.filter { $0.sequence > current.next && $0.sequence <= current.end ?? .max }
            for saved in mine where saved.point.isUsable {
                guard try isShared(saved.point.observedAt, by: segment.account) else { continue }
                let point = saved.point.withoutUnwritableNumbers
                try database.run("""
                    INSERT OR IGNORE INTO points(account, id, sequence, observed_at, body) VALUES (?, ?, ?, ?, ?)
                    """, [.id(segment.account), .id(point.id), .integer(saved.sequence), .date(point.observedAt),
                          .blob(try JSONEncoder().encode(point))])
            }
            if let last = mine.last?.sequence {
                try database.run("UPDATE segments SET next = ? WHERE id = ?", [.integer(last), .integer(segment.id)])
            }
            let finished = mine.isEmpty || mine.count < page.count
            if finished, current.end != nil {
                try database.run("DELETE FROM segments WHERE id = ?", [.integer(segment.id)])
            }
            return !finished
        }
    }

    /// The phone's history was replaced by a new, empty one, so old bookmarks mean nothing.
    func restartIfReplaced(_ feed: FeedState) throws {
        try database.transaction {
            guard let next = try database.run("SELECT next FROM segments WHERE end IS NULL").first?.integer(0),
                  feed.lastSequence < next else { return }
            try database.run("DELETE FROM segments WHERE end IS NOT NULL")
            try database.run("UPDATE segments SET next = 0")
            try database.run("UPDATE cleared SET through = ?", [.integer(feed.clearedThrough)])
        }
    }

    func hasSeenClear(_ through: Int64) throws -> Bool {
        (try database.run("SELECT through FROM cleared").first?.integer(0) ?? 0) >= through
    }

    /// The person cleared the phone's history: forget what was waiting, and ask the server to delete its copy.
    func clear(through sequence: Int64, upTo time: Date) throws {
        try database.transaction {
            guard try !hasSeenClear(sequence) else { return }
            try database.run("DELETE FROM points WHERE sequence <= ?", [.integer(sequence)])
            try database.run("UPDATE segments SET next = max(next, ?) WHERE end IS NULL", [.integer(sequence)])
            try database.run("DELETE FROM segments WHERE end <= ?", [.integer(sequence)])
            try database.run("INSERT INTO cleared VALUES (1, ?) ON CONFLICT(id) DO UPDATE SET through = excluded.through",
                [.integer(sequence)])
            if let account = try currentAccount() {
                try database.run("INSERT INTO commands(account, at_time) VALUES (?, ?)", [.id(account), .date(time)])
            }
        }
    }

    // MARK: Sharing

    private func isShared(_ time: Date, by account: UUID) throws -> Bool {
        try !database.run("""
            SELECT 1 FROM sharing WHERE account = ? AND since <= ? AND (until IS NULL OR until >= ?) LIMIT 1
            """, [.id(account), .date(time), .date(time)]).isEmpty
    }

    func sharesWithAnyone(_ account: UUID) throws -> Bool {
        try !database.run("SELECT 1 FROM sharing WHERE account = ? AND until IS NULL LIMIT 1", [.id(account)]).isEmpty
    }

    func sharedGroups(_ account: UUID) throws -> Set<UUID> {
        Set(try database.run("SELECT group_id FROM sharing WHERE account = ? AND until IS NULL", [.id(account)]).compactMap { $0.id(0) })
    }

    /// Takes effect on the phone at once. The server hears about it before any location is sent.
    func setSharing(_ on: Bool, group: UUID, account: UUID, at time: Date) throws {
        sharingRevision += 1
        try database.transaction {
            if on { try openSharing(group, account, since: time) } else { try closeSharing(group, account, until: time) }
            try database.run("INSERT INTO commands(account, group_id, turn_on, at_time) VALUES (?, ?, ?, ?)",
                [.id(account), .id(group), .integer(on ? 1 : 0), .date(time)])
        }
    }

    func groupsKnown(_ account: UUID) throws -> Bool {
        try database.run("SELECT groups_known FROM accounts WHERE account = ?", [.id(account)]).first?.integer(0) == 1
    }

    /// The server's list wins, except for a switch it hadn't heard about when it answered.
    func reconcile(sharing: [UUID: Bool], account: UUID, since revision: Int, now: Date) throws {
        guard revision == sharingRevision else { return }
        try database.transaction {
            let undecided = Set(try commands(for: account).compactMap { command -> UUID? in
                if case .sharing(let group, _, _) = command.action { group } else { nil }
            })
            let local = try sharedGroups(account)
            for (group, on) in sharing where on && !local.contains(group) && !undecided.contains(group) {
                // Turned on elsewhere. The server knows since when, and refuses anything older.
                let lastOff = try database.run("SELECT max(until) FROM sharing WHERE account = ? AND group_id = ?",
                    [.id(account), .id(group)]).first?.date(0)
                try openSharing(group, account, since: lastOff ?? .distantPast)
            }
            for group in local where sharing[group] != true && !undecided.contains(group) {
                try closeSharing(group, account, until: now)
            }
            try database.run("UPDATE accounts SET groups_known = 1 WHERE account = ?", [.id(account)])
        }
    }

    private func openSharing(_ group: UUID, _ account: UUID, since: Date) throws {
        try database.run("INSERT OR IGNORE INTO sharing(account, group_id, since) VALUES (?, ?, ?)",
            [.id(account), .id(group), .date(since)])
    }

    private func closeSharing(_ group: UUID, _ account: UUID, until: Date) throws {
        try database.run("UPDATE sharing SET until = ? WHERE account = ? AND group_id = ? AND until IS NULL",
            [.date(until), .id(account), .id(group)])
        try database.run("DELETE FROM sharing WHERE until < since")
    }

    // MARK: Sending

    func commands(for account: UUID) throws -> [Command] {
        try database.run("SELECT id, group_id, turn_on, from_time, at_time FROM commands WHERE account = ? ORDER BY id", [.id(account)]).map {
            if let group = $0.id(1) {
                Command(id: $0.integer(0)!, action: .sharing(group: group, on: $0.integer(2) == 1, at: $0.date(4)!))
            } else {
                Command(id: $0.integer(0)!, action: .deleteHistory(from: $0.date(3), to: $0.date(4)!))
            }
        }
    }

    func finish(_ command: Command) throws {
        sharingRevision += 1
        try database.run("DELETE FROM commands WHERE id = ?", [.integer(command.id)])
    }

    /// The server will never accept this switch, for example because the trip has ended.
    func refuse(_ command: Command, account: UUID, now: Date) throws {
        try database.transaction {
            try finish(command)
            if case .sharing(let group, true, _) = command.action { try closeSharing(group, account, until: now) }
        }
    }

    /// Newest first, so the map is right before the history is complete.
    func nextBatch(for account: UUID, limit: Int, now: Date) throws -> [LocationPoint] {
        try database.run("""
            SELECT body FROM points WHERE account = ? AND set_aside = 0 AND not_before <= ?
            ORDER BY observed_at DESC, sequence DESC LIMIT ?
            """, [.id(account), .date(now), .integer(Int64(limit))]).map {
            try JSONDecoder().decode(LocationPoint.self, from: $0.blob(0) ?? Data())
        }
    }

    /// Returns how many of the locations sent were settled. Anything the server didn't answer for stays.
    func settle(_ reply: RecordReply, sent: [LocationPoint], account: UUID, now: Date) throws -> Int {
        let sent = Dictionary(sent.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try database.transaction {
            var settled = 0
            for result in reply.results {
                guard let id = result.id, let point = sent[id], let status = result.status else { continue }
                let key: [Value] = [.id(account), .id(id)]
                switch status {
                case .stored, .duplicate, .expired, .deleted, .notShared:
                    try database.run("DELETE FROM points WHERE account = ? AND id = ?", key)
                case .invalid:
                    // Kept for a look, out of the way of the others.
                    try database.run("UPDATE points SET set_aside = 1 WHERE account = ? AND id = ?", key)
                case .future:
                    // The phone's clock is ahead. Try again when the server's clock gets there.
                    let wait = min(max(point.observedAt.timeIntervalSince(reply.serverTime) - 300, 60), 3_600)
                    try database.run("UPDATE points SET not_before = ? WHERE account = ? AND id = ?",
                        [.date(now.addingTimeInterval(wait))] + key)
                }
                settled += 1
            }
            if settled > 0 || sent.isEmpty {
                try database.run("UPDATE accounts SET last_confirmed = ? WHERE account = ?", [.date(now), .id(account)])
            }
            return settled
        }
    }

    /// This one location is too big to send. Never expected, but it must not block the rest.
    func setAside(_ id: UUID, account: UUID) throws {
        try database.run("UPDATE points SET set_aside = 1 WHERE account = ? AND id = ?", [.id(account), .id(id)])
    }

    func summary(of account: UUID) throws -> Summary {
        let row = try database.run("""
            SELECT count(*) FILTER (WHERE set_aside = 0), min(observed_at) FILTER (WHERE set_aside = 0),
              count(*) FILTER (WHERE set_aside = 1) FROM points WHERE account = ?
            """, [.id(account)])[0]
        let confirmed = try database.run("SELECT last_confirmed FROM accounts WHERE account = ?", [.id(account)]).first?.date(0)
        return Summary(waiting: Int(row.integer(0) ?? 0), oldest: row.date(1),
            setAside: Int(row.integer(2) ?? 0), lastConfirmed: confirmed)
    }

    /// When the first held-back location may be tried again.
    func nextHeld(for account: UUID, now: Date) throws -> Date? {
        try database.run("SELECT min(not_before) FROM points WHERE account = ? AND set_aside = 0 AND not_before > ?",
            [.id(account), .date(now)]).first?.date(0)
    }

    // MARK: Last answers, for opening the app without a connection

    func remember(_ body: Data, key: String, account: UUID) throws {
        try database.transaction {
            // An answer that arrives after signing out must not be kept.
            guard try currentAccount() == account else { return }
            try database.run("INSERT OR REPLACE INTO cache VALUES (?, ?, ?)", [.id(account), .text(key), .blob(body)])
        }
    }

    func remembered(_ key: String, account: UUID) throws -> Data? {
        try database.run("SELECT body FROM cache WHERE account = ? AND key = ?", [.id(account), .text(key)]).first?.blob(0)
    }

    func forget(_ key: String, account: UUID) throws {
        try database.run("DELETE FROM cache WHERE account = ? AND key = ?", [.id(account), .text(key)])
    }

    /// For the tests, which make the disk full.
    @discardableResult
    func probe(_ sql: String) throws -> [Row] { try database.run(sql) }
}
