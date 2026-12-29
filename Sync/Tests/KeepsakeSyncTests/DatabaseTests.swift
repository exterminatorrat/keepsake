import Foundation
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import KeepsakeSync

/// The real client against the real database functions. Runs only with `KS_SHIM` set to the address of
/// `local-server.py`, on a fresh database with every migration and the two test accounts in `auth.users`.
final class DatabaseTests: XCTestCase {
    func testTwoPeopleShareLoseTheirConnectionAndEndTheTrip() async throws {
        guard let address = ProcessInfo.processInfo.environment["KS_SHIM"], let url = URL(string: address) else {
            throw XCTSkip("Needs a local database")
        }
        let connected = Locked(true)
        let server = Server(url: url, publishableKey: "test") {
            guard connected.current else { throw URLError(.notConnectedToInternet) }
            return try await URLSession.shared.data(for: $0)
        }
        let feed = TestFeed()
        let outbox = try Outbox.open(at: FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID()).sqlite"))
        let tokens = TestTokens(ana)
        let engine = SyncEngine(outbox: outbox, feed: feed, server: server, tokens: tokens,
            device: { DeviceState(batteryLevel: 0.4, batteryCharging: false, lowPower: true) })
        let anas = Groups(account: ana, server: server, tokens: tokens, outbox: outbox, engine: engine)

        let benTokens = TestTokens(ben)
        let benOutbox = try Outbox(path: ":memory:")
        let benEngine = SyncEngine(outbox: benOutbox, feed: TestFeed(), server: server, tokens: benTokens)
        let bens = Groups(account: ben, server: server, tokens: benTokens, outbox: benOutbox, engine: benEngine)

        try await engine.signedIn(as: ana)
        await engine.finishCurrentRound()
        let operation = UUID()
        let created = try await anas.create("Made-up trip", kind: .trip, displayName: "Ana", operation: operation)
        let again = try await anas.create("Made-up trip", kind: .trip, displayName: "Ana", operation: operation)
        XCTAssertEqual(created, again)
        let group = try XCTUnwrap(created)
        let invite = try await anas.invite(to: group)
        XCTAssertGreaterThan(invite.expiresAt, Date())
        let wrong = try await bens.join(code: "WRONGCODE", displayName: "Ben")
        XCTAssertEqual(wrong, .invalidCode)
        let joined = try await bens.join(code: invite.code, displayName: "Ben")
        XCTAssertEqual(joined, .joined(group))
        let twice = try await bens.join(code: invite.code, displayName: "Ben")
        XCTAssertEqual(twice, .alreadyMember(group))
        try await anas.setDisplayName("Ana B", in: group)
        try await anas.shareHistory(days: nil, with: group)

        var seen = try await member(ana, in: group, seenBy: bens)
        XCTAssertEqual(seen.sharing, .off)
        XCTAssertEqual(seen.displayName, "Ana B")
        XCTAssertNil(seen.historyDays)
        XCTAssertNil(seen.location)
        XCTAssertNil(seen.device)

        // Switched on without a connection, then a walk without one.
        connected.with { $0 = false }
        try await engine.setSharing(true, group: group)
        await engine.finishCurrentRound()
        try await Task.sleep(for: .milliseconds(50))
        var ids: [UUID] = []
        for _ in 0..<150 {
            ids.append(feed.save(at: Date()))
            try await Task.sleep(for: .milliseconds(2))
        }
        await engine.wake(.routine)
        await engine.finishCurrentRound()
        var status = await engine.currentStatus()
        XCTAssertEqual(status.waiting, 150)
        XCTAssertEqual(status.state, .waitingForConnection)

        connected.with { $0 = true }
        await engine.wake(.connection)
        await engine.finishCurrentRound()
        status = await engine.currentStatus()
        XCTAssertEqual(status.waiting, 0)
        XCTAssertEqual(status.setAside, 0)
        XCTAssertEqual(status.state, .upToDate)

        seen = try await member(ana, in: group, seenBy: bens)
        XCTAssertEqual(seen.sharing, .on)
        XCTAssertEqual(seen.location?.latitude, 10)
        XCTAssertEqual(seen.device?.batteryLevel ?? 0, 0.4, accuracy: 0.01)
        XCTAssertEqual(seen.device?.lowPower, true)
        let from = Date().addingTimeInterval(-3_600), to = Date().addingTimeInterval(3_600)
        let day = try await bens.day(of: ana, in: group, from: from, to: to)
        XCTAssertEqual(day.map(\.id), ids)
        let hidden = try await anas.day(of: ben, in: group, from: from, to: to)
        XCTAssertEqual(hidden, [])
        let mine = try await anas.all()
        XCTAssertEqual(mine.map(\.sharing), [true])
        XCTAssertEqual(mine.first?.memberCount, 2)

        // Deleting reaches the server's copy too.
        feed.clear()
        await engine.historyCleared(at: Date())
        await engine.finishCurrentRound()
        let cleared = try await bens.day(of: ana, in: group, from: from, to: to)
        XCTAssertEqual(cleared, [])

        // The trip ends on another phone while this one still thinks it's sharing.
        do {
            try await bens.endTrip(group)
            XCTFail("Only the owner can end it")
        } catch { guard case .refused = error as? SyncFailure else { return XCTFail("\(error)") } }
        try await anas.endTrip(group)
        await engine.wake(.opened)
        await engine.finishCurrentRound()
        let shared = try await engine.sharedGroups()
        XCTAssertEqual(shared, [])
        do {
            _ = try await bens.snapshot(of: group)
        } catch { XCTFail("Members can still open an ended trip: \(error)") }
        try await bens.leave(group)
        do {
            _ = try await bens.snapshot(of: group)
            XCTFail("Someone who left sees nothing")
        } catch { XCTAssertEqual(error as? SyncFailure, .refused(code: "KSL04")) }
    }

    private func member(_ person: UUID, in group: UUID, seenBy viewer: Groups) async throws -> GroupSnapshot.Member {
        let snapshot = try await viewer.snapshot(of: group)
        XCTAssertLessThan(abs(snapshot.serverTime.timeIntervalSinceNow), 60)
        return try XCTUnwrap(snapshot.members.first { $0.id == person })
    }
}
