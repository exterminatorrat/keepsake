import Foundation

public struct SyncStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case signedOut
        case upToDate
        case sending
        /// Nothing gets through. The next try is already planned.
        case waitingForConnection
        /// The connection works, but the server is busy, full or asleep.
        case waitingForServer
        case needsSignIn
        /// This phone can't write to its own storage, usually because it is full.
        case storageProblem
    }

    public var state: State = .signedOut
    public var waiting = 0
    /// When the oldest waiting location was measured.
    public var oldestWaiting: Date?
    public var lastConfirmed: Date?
    /// Locations the server can't use. They don't block the others.
    public var setAside = 0

    public init(state: State = .signedOut) { self.state = state }
}

/// Times the engine uses. Tests replace them.
public struct SyncClock: Sendable {
    /// The phone's clock, which the person can change.
    var now: @Sendable () -> Date
    /// Seconds that only go up, also while the phone sleeps.
    var uptime: @Sendable () -> TimeInterval
    /// Until this uptime.
    var sleep: @Sendable (TimeInterval) async throws -> Void
    /// Between 0 and 1, so many phones don't all come back at the same moment.
    var chance: @Sendable () -> Double

    public static var system: SyncClock {
        let start = ContinuousClock.now
        return SyncClock(
            now: { Date() },
            uptime: { (ContinuousClock.now - start) / .seconds(1) },
            sleep: { try await Task.sleep(until: start + .seconds($0), tolerance: .seconds(1), clock: .continuous) },
            chance: { Double.random(in: 0...1) }
        )
    }
}

/// Moves saved locations from the phone to the server: at once when it can, later when it can't.
public actor SyncEngine {
    public enum Reason: Sendable {
        /// Something was saved, or iOS woke the app. Call this on every wake-up.
        case routine
        /// The connection came back.
        case connection
        /// The person opened the app.
        case opened
    }

    private enum Limits {
        static let firstBatch = 20
        static let largestBatch = 100
        static let page = 200
        /// Often enough for a live map, rarely enough to let the radio rest in between.
        static let pause: TimeInterval = 20
        static let pauseInLowPower: TimeInterval = 60
        /// A phone at rest says it's still there this often.
        static let signOfLife: TimeInterval = 240
        static let firstRetry: TimeInterval = 2
        static let slowestRetry: TimeInterval = 300
    }

    private let outbox: Outbox
    private let feed: any LocationFeed
    private let server: Server
    private let tokens: any TokenSource
    private let device: @Sendable () async -> DeviceState?
    private let clock: SyncClock

    private var status = SyncStatus()
    private var listeners: [UUID: AsyncStream<SyncStatus>.Continuation] = [:]

    private var run: Task<Void, Never>?
    /// What to do when the current round ends, if something happened during it.
    private var next: Reason?
    private var stopping = false
    private var timer: Task<Void, Never>?
    private var timerDue: TimeInterval?

    private var failures = 0
    /// Not before this, whatever happens on the phone: the server asked for it.
    private var serverSaysWaitUntil: TimeInterval = 0
    private var retryAt: TimeInterval = 0
    private var lastSent: TimeInterval?
    private var lastContact: TimeInterval?
    private var lastSentStationary: Bool?
    private var lowPower = false
    private var batchSize = Limits.firstBatch
    private var groupsAreStale = false
    private var clearedAt: Date?

    public init(
        outbox: Outbox, feed: any LocationFeed, server: Server, tokens: any TokenSource,
        device: @escaping @Sendable () async -> DeviceState? = { nil }, clock: SyncClock = .system
    ) {
        self.outbox = outbox
        self.feed = feed
        self.server = server
        self.tokens = tokens
        self.device = device
        self.clock = clock
    }

    // MARK: What the app tells it

    /// Call on every launch with a signed-in account, and after signing in.
    public func signedIn(as account: UUID) async throws {
        defer { stopping = false }
        if try await outbox.currentAccount() != account { await stop() }
        try await outbox.signIn(account, feed: try await feed.state())
        stopping = false
        await wake(.opened)
    }

    /// Call before the sign-in is thrown away. Unsent locations stay, for this account only.
    public func signedOut() async throws {
        await stop()
        defer { stopping = false }
        try await outbox.signOut(feed: try await feed.state())
        await refreshStatus(.signedOut)
    }

    /// Works without a connection. Off takes effect on this phone immediately.
    public func setSharing(_ on: Bool, group: UUID) async throws {
        guard let account = try await outbox.currentAccount() else { throw SyncFailure.signInNeeded }
        try await outbox.setSharing(on, group: group, account: account, at: clock.now())
        await wake(.opened)
    }

    /// Which groups this phone is sharing with, including switches the server hasn't heard about yet.
    public func sharedGroups() async throws -> Set<UUID> {
        guard let account = try await outbox.currentAccount() else { return [] }
        return try await outbox.sharedGroups(account)
    }

    /// The tracker's history was cleared at this time.
    public func historyCleared(at time: Date) async {
        clearedAt = time
        await wake(.opened)
    }

    func learned(_ groups: [GroupSummary], account: UUID, since revision: Int) async {
        try? await reconcile(groups, account: account, since: revision)
        await wake(.routine)
    }

    public func wake(_ reason: Reason) async {
        guard !stopping else { return }
        let account: UUID
        do {
            guard let current = try await outbox.currentAccount() else { return await refreshStatus(.signedOut) }
            account = current
        } catch {
            // Reading the queue failed. That is not the same as being signed out.
            await refreshStatus(.storageProblem)
            return schedule(at: clock.uptime() + Limits.slowestRetry)
        }
        switch reason {
        case .connection, .opened:
            failures = 0
            retryAt = 0
            if reason == .opened { groupsAreStale = true }
            guard run == nil else {
                next = reason
                // A request that began on the old connection would only time out.
                if reason == .connection { run?.cancel() }
                return
            }
            schedule(at: max(clock.uptime(), serverSaysWaitUntil))
        case .routine:
            guard run == nil else {
                next = next ?? .routine
                return
            }
            try? await collect(account)
            await refreshStatus()
            let time = await nextRoutineTime(account)
            schedule(at: time)
        }
    }

    /// Finishes when the current round has. For the short time iOS gives an app in the background.
    public func finishCurrentRound() async {
        while let run { await run.value }
    }

    public func currentStatus() -> SyncStatus { status }

    public func statuses() -> AsyncStream<SyncStatus> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: SyncStatus.self, bufferingPolicy: .bufferingNewest(1))
        continuation.yield(status)
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.stopListening(id) } }
        return stream
    }

    private func stopListening(_ id: UUID) { listeners[id] = nil }

    // MARK: When to send

    private func nextRoutineTime(_ account: UUID) async -> TimeInterval {
        let now = clock.uptime()
        var time = max(now, retryAt, serverSaysWaitUntil)
        guard let lastSent else { return time }
        let next = try? await outbox.nextBatch(for: account, limit: 1, now: clock.now()).first
        // Setting off and arriving are what people look for, so they don't wait.
        if let next, let lastSentStationary, next.stationary != lastSentStationary { return time }
        time = max(time, lastSent + (lowPower ? Limits.pauseInLowPower : Limits.pause))
        return time
    }

    private func schedule(at time: TimeInterval) {
        guard time > clock.uptime() else {
            timer?.cancel()
            timer = nil
            timerDue = nil
            begin()
            return
        }
        if let timerDue, timerDue <= time, timerDue > clock.uptime() { return }
        timer?.cancel()
        timerDue = time
        timer = Task { [clock] in
            guard (try? await clock.sleep(time)) != nil, !Task.isCancelled else { return }
            self.timerFired()
        }
    }

    /// A planned try whose time has come but that hasn't begun yet. Lets tests wait for it.
    var isOverdue: Bool { timerDue.map { $0 <= clock.uptime() } ?? false }

    private func timerFired() {
        timer = nil
        timerDue = nil
        begin()
    }

    private func begin() {
        guard run == nil, !stopping else { return }
        next = nil
        run = Task { await self.round() }
    }

    private func stop() async {
        stopping = true
        run?.cancel()
        while let run { await run.value }
        failures = 0
        retryAt = 0
        timer?.cancel()
        timer = nil
        timerDue = nil
        lastSent = nil
        lastContact = nil
        lastSentStationary = nil
        serverSaysWaitUntil = 0
        batchSize = Limits.firstBatch
    }

    // MARK: One round

    private func round() async {
        var end = SyncStatus.State.upToDate
        do {
            try await sendEverything()
            failures = 0
            retryAt = 0
        } catch {
            let retry: TimeInterval
            (end, retry) = plan(after: error)
            retryAt = clock.uptime() + retry
        }
        await refreshStatus(end)
        run = nil
        guard !stopping else { return }

        if let reason = next {
            next = nil
            await wake(reason)
        }
        if end != .upToDate {
            schedule(at: max(retryAt, serverSaysWaitUntil))
        } else if let account = try? await outbox.currentAccount(),
                  let held = try? await outbox.nextHeld(for: account, now: clock.now()) {
            schedule(at: clock.uptime() + max(1, held.timeIntervalSince(clock.now())))
        }
    }

    private func plan(after error: any Error) -> (SyncStatus.State, TimeInterval) {
        // Stopped on purpose, so it doesn't count as a failure.
        guard !Task.isCancelled else { return (.waitingForConnection, Limits.firstRetry) }
        failures += 1
        let longest = min(Limits.slowestRetry, Limits.firstRetry * pow(2, Double(min(failures - 1, 20))))
        let wait = longest * (0.5 + 0.5 * clock.chance())
        switch error {
        case SyncFailure.signInNeeded:
            return (.needsSignIn, Limits.slowestRetry)
        case SyncFailure.slowDown(let asked):
            let asked = min(max(asked ?? wait, 1), 3_600)
            serverSaysWaitUntil = clock.uptime() + asked
            return (.waitingForServer, asked)
        case SyncFailure.unreachable, SyncFailure.unexpectedReply:
            return (.waitingForConnection, wait)
        case is SyncFailure:
            return (.waitingForServer, wait)
        default:
            return (.storageProblem, wait)
        }
    }

    private func sendEverything() async throws {
        guard let account = try await outbox.currentAccount() else { return }
        if try await !outbox.groupsKnown(account) || groupsAreStale {
            // Locations wait in the phone's own history until it's known whether they are shared.
            await refreshStatus(.sending)
            groupsAreStale = false
            do {
                let revision = await outbox.sharingRevision
                let groups: [GroupSummary] = try await authorized(tokens, as: account) { [server] in
                    try await server.call("my_groups", [String: String](), token: $0)
                }
                try await reconcile(groups, account: account, since: revision)
                lastContact = clock.uptime()
            } catch {
                groupsAreStale = true
                try? await collect(account)
                throw error
            }
        }
        var storageProblem: (any Error)?
        while true {
            try Task.checkCancellation()
            guard try await outbox.currentAccount() == account else { return }
            // With a full disk nothing new fits in the queue, but what's in it can still go out.
            do { try await collect(account) } catch { storageProblem = error }
            try await sendCommands(account)
            let batch = try await outbox.nextBatch(for: account, limit: batchSize, now: clock.now())
            if batch.isEmpty {
                if let storageProblem { throw storageProblem }
                guard try await outbox.sharesWithAnyone(account),
                      lastContact.map({ clock.uptime() - $0 >= Limits.signOfLife }) ?? true else { return }
            }
            await refreshStatus(.sending)
            try await send(batch, account)
            if batch.isEmpty { return }
        }
    }

    private func send(_ batch: [LocationPoint], _ account: UUID) async throws {
        let device = await device()
        lowPower = device?.lowPower ?? false
        do {
            let reply = try await authorized(tokens, as: account) { [server] in
                try await server.record(batch, device: device, token: $0)
            }
            let settled = try await outbox.settle(reply, sent: batch, account: account, now: clock.now())
            // An answer that settles nothing would otherwise be asked for again and again.
            guard settled > 0 || batch.isEmpty else { throw SyncFailure.unexpectedReply }
            if reply.results.contains(where: { $0.status == .notShared }) { groupsAreStale = true }
            lastContact = clock.uptime()
            if let newest = batch.first {
                lastSent = clock.uptime()
                lastSentStationary = newest.stationary
                failures = 0
                batchSize = min(batchSize * 2, Limits.largestBatch)
            }
        } catch SyncFailure.tooLarge {
            if batch.count > 1 { batchSize = max(1, batch.count / 2) } else if let only = batch.first {
                try await outbox.setAside(only.id, account: account)
            } else { throw SyncFailure.unavailable }
        } catch SyncFailure.unreachable {
            // A weak connection may still manage a smaller request.
            batchSize = max(5, batchSize / 2)
            throw SyncFailure.unreachable
        }
    }

    /// Switches and deletions go first, in the order they were made.
    private func sendCommands(_ account: UUID) async throws {
        for command in try await outbox.commands(for: account) {
            try Task.checkCancellation()
            await refreshStatus(.sending)
            do {
                try await authorized(tokens, as: account) { [server] in try await server.perform(command.action, token: $0) }
                try await outbox.finish(command)
            } catch SyncFailure.refused(let code) where code.hasPrefix("KSL") {
                try await outbox.refuse(command, account: account, now: clock.now())
                groupsAreStale = true
            }
        }
    }

    private func reconcile(_ groups: [GroupSummary], account: UUID, since revision: Int) async throws {
        try await outbox.reconcile(sharing: Dictionary(groups.map { ($0.id, $0.sharing && $0.endedAt == nil) },
            uniquingKeysWith: { first, _ in first }), account: account, since: revision, now: clock.now())
    }

    /// Copies newly saved locations into the queue. Needs no connection.
    private func collect(_ account: UUID) async throws {
        let state = try await feed.state()
        try await outbox.restartIfReplaced(state)
        if try await !outbox.hasSeenClear(state.clearedThrough) {
            // Without the exact time, use the moment just before the first location saved after it.
            let after = try await feed.points(after: state.clearedThrough, limit: 1).first?.point.observedAt
            let time = clearedAt ?? after?.addingTimeInterval(-0.001) ?? clock.now()
            try await outbox.clear(through: state.clearedThrough, upTo: time)
        }
        clearedAt = nil
        guard try await outbox.groupsKnown(account) else { return }
        for segment in try await outbox.segments(of: account) {
            var current: Outbox.Segment? = segment
            while let segment = current {
                let page = try await feed.points(after: segment.next, limit: Limits.page)
                let more = try await outbox.take(page, for: segment)
                current = more ? try await outbox.segments(of: account).first { $0.id == segment.id } : nil
            }
        }
    }

    // MARK: Status

    private func refreshStatus(_ state: SyncStatus.State? = nil) async {
        var next = status
        if let state { next.state = state }
        if let account = try? await outbox.currentAccount(), let summary = try? await outbox.summary(of: account) {
            next.waiting = summary.waiting
            next.oldestWaiting = summary.oldest
            next.lastConfirmed = summary.lastConfirmed
            next.setAside = summary.setAside
        } else {
            next = SyncStatus(state: next.state)
        }
        guard next != status else { return }
        status = next
        for listener in listeners.values { listener.yield(next) }
    }
}
