import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import KeepsakeSync

// All people, places and times here are made up.

let ana = UUID(uuidString: "a0000000-0000-4000-8000-000000000001")!
let ben = UUID(uuidString: "b0000000-0000-4000-8000-000000000001")!
let family = UUID(uuidString: "f0000000-0000-4000-8000-000000000001")!
let trip = UUID(uuidString: "f0000000-0000-4000-8000-000000000002")!
let start = Date(timeIntervalSince1970: 1_800_000_000)

final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func with<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
    var current: Value { with { $0 } }
}

/// Time that only moves when a test says so.
final class TestTime: Sendable {
    private struct Sleeper {
        let until: TimeInterval
        let resume: CheckedContinuation<Void, any Error>
    }
    private struct State {
        var elapsed: TimeInterval = 0
        /// How far the phone's own clock is off.
        var offset: TimeInterval = 0
        var sleepers: [UUID: Sleeper] = [:]
    }
    private let state = Locked(State())

    var elapsed: TimeInterval { state.with { $0.elapsed } }
    var now: Date { state.with { start.addingTimeInterval($0.elapsed + $0.offset) } }
    func setClockOff(by offset: TimeInterval) { state.with { $0.offset = offset } }

    /// How long until the engine has planned to do something.
    var nextAlarm: TimeInterval? { state.with { state in state.sleepers.values.map { $0.until - state.elapsed }.min() } }

    func advance(_ seconds: TimeInterval) {
        let due = state.with { state -> [Sleeper] in
            state.elapsed += seconds
            let due = state.sleepers.filter { $0.value.until <= state.elapsed }
            for key in due.keys { state.sleepers[key] = nil }
            return Array(due.values)
        }
        for sleeper in due { sleeper.resume.resume() }
    }

    var clock: SyncClock {
        SyncClock(now: { self.now }, uptime: { self.elapsed }, sleep: { try await self.sleep(until: $0) }, chance: { 1 })
    }

    private func sleep(until time: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let result: Result<Void, any Error>? = state.with {
                    if Task.isCancelled { return .failure(CancellationError()) }
                    if time <= $0.elapsed { return .success(()) }
                    $0.sleepers[id] = Sleeper(until: time, resume: continuation)
                    return nil
                }
                if let result { continuation.resume(with: result) }
            }
        } onCancel: {
            state.with { $0.sleepers.removeValue(forKey: id) }?.resume.resume(throwing: CancellationError())
        }
    }
}

/// Stands in for the tracker's saved history.
final class TestFeed: LocationFeed {
    struct State {
        var saved: [SavedPoint] = []
        var last: Int64 = 0
        var cleared: Int64 = 0
        var broken = false
    }
    let state = Locked(State())

    func points(after sequence: Int64, limit: Int) async throws -> [SavedPoint] {
        try state.with { state in
            if state.broken { throw CocoaError(.fileReadNoPermission) }
            let floor = max(sequence, state.cleared)
            // Sorted by sequence, so the start can be found without looking at every row.
            var low = 0, high = state.saved.count
            while low < high {
                let middle = (low + high) / 2
                if state.saved[middle].sequence > floor { high = middle } else { low = middle + 1 }
            }
            return Array(state.saved[low...].prefix(limit))
        }
    }

    func state() async throws -> FeedState {
        try state.with {
            if $0.broken { throw CocoaError(.fileReadNoPermission) }
            return FeedState(lastSequence: $0.last, clearedThrough: $0.cleared)
        }
    }

    @discardableResult
    func save(at time: Date, stationary: Bool = false, id: UUID = UUID()) -> UUID {
        state.with {
            $0.last += 1
            $0.saved.append(SavedPoint(sequence: $0.last, point: LocationPoint(
                id: id, observedAt: time, latitude: 10, longitude: 20, horizontalAccuracy: 5,
                stationary: stationary, quality: "precise", movement: "walking")))
        }
        return id
    }

    func clear() { state.with { $0.cleared = $0.last; $0.saved = [] } }
}

func token(for account: UUID) -> String {
    let claims = Data("{\"sub\":\"\(account.uuidString.lowercased())\",\"role\":\"authenticated\"}".utf8).base64EncodedString()
    return "e30.\(claims.replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")).x"
}

final class TestTokens: TokenSource {
    struct State {
        var signedIn: UUID?
        var canRefresh = true
        var refreshes = 0
        var version = 0
        /// Simulates a bug in the app: hands out this account's token whoever is asked for.
        var wrong: UUID?
    }
    let state = Locked(State())
    init(_ account: UUID?) { state.with { $0.signedIn = account } }

    func accessToken(for account: UUID, refresh: Bool) async throws -> String {
        try state.with {
            if let wrong = $0.wrong { return token(for: wrong) }
            guard $0.signedIn == account else { throw SyncFailure.signInNeeded }
            if refresh {
                $0.refreshes += 1
                guard $0.canRefresh else { throw SyncFailure.signInNeeded }
            }
            return token(for: account)
        }
    }
}

/// A small stand-in for the database, with a connection that can fail in every way we could think of.
final class TestServer: Sendable {
    enum Connection: Sendable {
        case good
        case none
        /// The server does the work, but the answer never arrives.
        case answerLost
        /// Never answers until the request is given up.
        case stuck
        case status(Int, headers: [String: String] = [:], body: String = "")
        /// Answers for only this many locations.
        case partial(Int)
    }

    struct Call: Sendable {
        let function: String
        let account: UUID
        let points: [UUID]
        let sharing: Bool?
    }

    struct State {
        var connection = Connection.good
        /// Used up first, one for each request.
        var script: [Connection] = []
        var calls: [Call] = []
        var attempts = 0
        var stored: [UUID: [UUID: Int]] = [:]
        /// In the order they arrived.
        var arrivals: [UUID] = []
        var sharing: [UUID: Set<UUID>] = [ana: [family]]
        var answers: [UUID: String] = [:]
        var deletedUpTo: [UUID: Date] = [:]
        var refusal: [String: String] = [:]
        var largestBatch = 100
    }

    let state = Locked(State())
    let time: TestTime
    init(_ time: TestTime) { self.time = time }

    var server: Server {
        Server(url: URL(string: "https://server.invalid")!, publishableKey: "test") { try await self.answer($0) }
    }

    func set(_ connection: Connection) { state.with { $0.connection = connection } }
    func stored(_ account: UUID = ana) -> Set<UUID> { state.with { Set($0.stored[account, default: [:]].keys) } }
    var attempts: Int { state.with { $0.attempts } }
    var calls: [Call] { state.with { $0.calls } }

    func answer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let connection = state.with { state -> Connection in
            state.attempts += 1
            return state.script.isEmpty ? state.connection : state.script.removeFirst()
        }
        func reply(_ status: Int, _ body: Data, _ headers: [String: String] = [:]) -> (Data, URLResponse) {
            (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
        switch connection {
        case .good, .partial: break
        case .none: throw URLError(.notConnectedToInternet)
        case .answerLost:
            _ = handle(request, limit: nil)
            throw URLError(.networkConnectionLost)
        case .stuck:
            try await Task.sleep(for: .seconds(3_600))
        case .status(let code, let headers, let body): return reply(code, Data(body.utf8), headers)
        }
        var limit: Int?
        if case .partial(let count) = connection { limit = count }
        let (status, body) = handle(request, limit: limit)
        return reply(status, try JSONSerialization.data(withJSONObject: body))
    }

    private func handle(_ request: URLRequest, limit: Int?) -> (Int, Any) {
        let function = request.url!.lastPathComponent
        let account = subject(of: String(request.value(forHTTPHeaderField: "Authorization")!.dropFirst(7)))!
        let body = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let points = body["p_points"] as? [[String: Any]] ?? []
        let ids = points.map { UUID(uuidString: $0["id"] as! String)! }
        let now = time.now
        return state.with { state in
            state.calls.append(Call(function: function, account: account, points: ids, sharing: body["p_sharing"] as? Bool))
            if let code = state.refusal[function] { return (400, ["code": code, "message": "refused"]) }
            switch function {
            case "my_groups":
                return (200, state.sharing[account, default: []].map { groupJSON($0, sharing: true) })
            case "set_sharing":
                let group = UUID(uuidString: body["p_group_id"] as! String)!
                if body["p_sharing"] as! Bool { state.sharing[account, default: []].insert(group) }
                else { state.sharing[account]?.remove(group) }
                return (200, ["outcome": "saved"])
            case "delete_location_history":
                state.deletedUpTo[account] = ServerJSON.date(from: body["p_to"] as! String)!
                state.stored[account] = [:]
                return (200, ["outcome": "deleted"])
            case "record_locations":
                if points.count > state.largestBatch { return (400, ["code": "KSL06", "message": "batch_too_large"]) }
                let results = ids.map { id -> [String: String] in
                    let name = id.uuidString.lowercased()
                    if let answer = state.answers[id] { return ["id": name, "status": answer] }
                    let copies = state.stored[account, default: [:]][id, default: 0]
                    state.stored[account, default: [:]][id] = copies + 1
                    if copies == 0 { state.arrivals.append(id) }
                    return ["id": name, "status": copies == 0 ? "stored" : "duplicate"]
                }
                return (200, ["results": Array(results.prefix(limit ?? results.count)), "server_time": ServerJSON.string(from: now)])
            default: return (404, ["code": "PGRST202"])
            }
        }
    }
}

func groupJSON(_ id: UUID, sharing: Bool) -> [String: Any] {
    ["id": id.uuidString.lowercased(), "name": "Test", "kind": "standing", "ended_at": NSNull(), "role": "owner",
     "display_name": "Test", "history_days": 7, "sharing": sharing, "member_count": 2]
}

/// One phone: its history, its queue on disk and its connection.
final class TestPhone {
    let time = TestTime()
    let feed = TestFeed()
    let server: TestServer
    let tokens: TestTokens
    let file: URL
    let device = Locked<DeviceState?>(DeviceState(batteryLevel: 0.5))
    private(set) var outbox: Outbox
    private(set) var engine: SyncEngine
    private var app = Locked(true)

    init(account: UUID? = ana) throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID()).sqlite")
        server = TestServer(time)
        tokens = TestTokens(account)
        outbox = try Outbox.open(at: file)
        engine = Self.engine(app, outbox, feed, server, tokens, device, time)
    }

    /// The app is gone in the middle of whatever it was doing, and starts again with only what's on disk.
    func restart() throws {
        app.with { $0 = false }
        app = Locked(true)
        outbox = try Outbox.open(at: file)
        engine = Self.engine(app, outbox, feed, server, tokens, device, time)
    }

    private static func engine(
        _ app: Locked<Bool>, _ outbox: Outbox, _ feed: TestFeed, _ server: TestServer, _ tokens: TestTokens,
        _ device: Locked<DeviceState?>, _ time: TestTime
    ) -> SyncEngine {
        // Once the app is gone, nothing it had started may still happen.
        @Sendable func checkRunning() async throws { if !app.current { try await Task.sleep(for: .seconds(3_600)) } }
        let clock = time.clock
        return SyncEngine(outbox: outbox, feed: feed,
            server: Server(url: URL(string: "https://server.invalid")!, publishableKey: "test") {
                try await checkRunning()
                let answer = try await server.answer($0)
                try await checkRunning()
                return answer
            },
            tokens: tokens, device: { device.current },
            clock: SyncClock(now: clock.now, uptime: clock.uptime, sleep: {
                try await clock.sleep($0)
                try await checkRunning()
            }, chance: clock.chance))
    }

    func signIn(_ account: UUID = ana) async throws {
        tokens.state.with { $0.signedIn = account }
        try await engine.signedIn(as: account)
        await engine.finishCurrentRound()
    }

    /// Saves locations five seconds apart, oldest first.
    @discardableResult
    func walk(_ count: Int, tell: Bool = true) async -> [UUID] {
        var ids: [UUID] = []
        for _ in 0..<count {
            // Saved before time moves, so a planned try that starts right then always sees it.
            ids.append(feed.save(at: time.now.addingTimeInterval(5)))
            time.advance(5)
        }
        if tell { await wake() }
        return ids
    }

    func wake(_ reason: SyncEngine.Reason = .routine) async {
        await startPlannedWork()
        await engine.wake(reason)
        await finishPlannedWork()
    }

    private func startPlannedWork() async {
        while await engine.isOverdue { try? await Task.sleep(for: .microseconds(50)) }
    }

    private func finishPlannedWork() async {
        await startPlannedWork()
        await engine.finishCurrentRound()
    }

    /// Lets planned work happen until nothing more is planned within this time.
    func pass(_ seconds: TimeInterval, step: TimeInterval = 5) async {
        var left = seconds
        while left > 0 {
            time.advance(min(step, left))
            left -= step
            await finishPlannedWork()
        }
    }

    func status() async -> SyncStatus { await engine.currentStatus() }
}

func eventually(_ what: String, _ condition: () async -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
    for _ in 0..<10_000 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(2))
    }
    XCTFail("Never happened: \(what)", file: file, line: line)
}
