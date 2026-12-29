import Foundation
import XCTest
@testable import KeepsakeSync

final class SyncTests: XCTestCase {
    // MARK: Losing and finding the connection

    func testWaitsOfflineThenSendsNewestFirstTheMomentItReconnects() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.none)
        let ids = await phone.walk(150)
        var status = await phone.status()
        XCTAssertEqual(status.state, .waitingForConnection)
        XCTAssertEqual(status.waiting, 150)
        XCTAssertEqual(status.oldestWaiting, start.addingTimeInterval(5))

        phone.server.set(.good)
        await phone.wake(.connection) // No time passes.
        XCTAssertEqual(phone.server.stored(), Set(ids))
        XCTAssertEqual(phone.server.state.with { $0.arrivals }, ids.reversed())
        status = await phone.status()
        XCTAssertEqual(status.state, .upToDate)
        XCTAssertEqual(status.waiting, 0)
        XCTAssertNil(status.oldestWaiting)
    }

    func testSendsByItselfWhenNobodySaysTheConnectionIsBack() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.none)
        let ids = await phone.walk(3)
        phone.server.set(.good)
        await phone.pass(310)
        XCTAssertEqual(phone.server.stored(), Set(ids))
    }

    func testALostAnswerIsSentAgainAndKeptOnce() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.state.with { $0.script = [.answerLost, .answerLost] }
        let ids = await phone.walk(10)
        XCTAssertEqual(phone.server.stored(), Set(ids), "The server has them")
        var status = await phone.status()
        XCTAssertEqual(status.waiting, 10, "The phone can't know that yet")
        await phone.pass(60)
        status = await phone.status()
        XCTAssertEqual(status.waiting, 0)
        XCTAssertEqual(phone.server.state.with { $0.arrivals.count }, 10)
    }

    func testOnlyWhatTheServerAnsweredForIsRemoved() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.state.with { $0.script = [.partial(4), .none] }
        await phone.walk(10)
        let status = await phone.status()
        XCTAssertEqual(status.waiting, 6)
    }

    func testAnEmptyAnswerDoesNotLoop() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.partial(0))
        let before = phone.server.attempts
        await phone.walk(3)
        XCTAssertEqual(phone.server.attempts, before + 1)
        let status = await phone.status()
        XCTAssertEqual(status.waiting, 3)
    }

    func testARequestStuckOnTheOldConnectionDoesNotHoldUpTheNewOne() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.state.with { $0.script = [.stuck] }
        let before = phone.server.attempts
        phone.time.advance(30)
        let id = phone.feed.save(at: phone.time.now)
        await phone.engine.wake(.routine)
        await eventually("a stuck request") { phone.server.attempts > before }
        await phone.wake(.connection)
        XCTAssertEqual(phone.server.stored(), [id])
    }

    func testAHotelSignInPageLosesNothing() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.state.with {
            $0.script = [.status(200, body: "<html>Welcome</html>"), .status(302, headers: ["Location": "https://hotel.invalid"])]
        }
        let ids = await phone.walk(5)
        var status = await phone.status()
        XCTAssertEqual(status.state, .waitingForConnection)
        XCTAssertEqual(status.waiting, 5)
        await phone.pass(60)
        XCTAssertEqual(phone.server.stored(), Set(ids))
        status = await phone.status()
        XCTAssertEqual(status.waiting, 0)
    }

    // MARK: Waiting politely

    func testWaitsGrowToFiveMinutesAndNewLocationsDoNotShortenThem() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.none)
        await phone.walk(1)
        var waits: [TimeInterval] = []
        for _ in 0..<10 {
            await eventually("a planned try") { phone.time.nextAlarm != nil }
            let wait = phone.time.nextAlarm!
            waits.append(wait)
            let before = phone.server.attempts
            phone.feed.save(at: phone.time.now)
            await phone.wake() // Another location doesn't cause an extra try.
            XCTAssertEqual(phone.server.attempts, before)
            phone.time.advance(wait)
            await eventually("the next try") { phone.server.attempts == before + 1 }
            await phone.engine.finishCurrentRound()
        }
        XCTAssertEqual(waits, [2, 4, 8, 16, 32, 64, 128, 256, 300, 300])
    }

    func testAServerThatAsksForTimeGetsItEvenAfterReconnecting() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.state.with { $0.script = [.status(429, headers: ["Retry-After": "90"])] }
        let ids = await phone.walk(2)
        let before = phone.server.attempts
        await phone.wake(.connection)
        await phone.wake(.opened)
        await phone.pass(80)
        XCTAssertEqual(phone.server.attempts, before)
        await phone.pass(15)
        XCTAssertEqual(phone.server.stored(), Set(ids))
    }

    func testAFullPausedOrMissingDatabaseLosesNothing() async throws {
        for code in [402, 404, 500, 503, 540] {
            let phone = try TestPhone()
            try await phone.signIn()
            phone.server.set(.status(code, body: "{\"code\":\"25006\"}"))
            let ids = await phone.walk(3)
            await phone.pass(120)
            var status = await phone.status()
            XCTAssertEqual(status.state, .waitingForServer, "\(code)")
            XCTAssertEqual(status.waiting, 3, "\(code)")
            phone.server.set(.good)
            await phone.wake(.opened)
            XCTAssertEqual(phone.server.stored(), Set(ids), "\(code)")
            status = await phone.status()
            XCTAssertEqual(status.state, .upToDate, "\(code)")
        }
    }

    func testMovingIsSentEveryTwentySecondsAndArrivingAtOnce() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        await phone.walk(1)
        let before = phone.server.attempts
        await phone.walk(1)
        await phone.walk(1)
        XCTAssertEqual(phone.server.attempts, before, "10 seconds later: too soon")
        phone.feed.save(at: phone.time.now, stationary: true)
        await phone.wake()
        XCTAssertEqual(phone.server.attempts, before + 1, "Stopped moving: right away")
        XCTAssertEqual(phone.server.stored().count, 4)
        await phone.walk(1, tell: false)
        await phone.wake() // Setting off again.
        XCTAssertEqual(phone.server.attempts, before + 2)
        await phone.walk(1)
        await phone.pass(20)
        XCTAssertEqual(phone.server.stored().count, 6)
        XCTAssertEqual(phone.server.attempts, before + 3)
    }

    func testLowPowerModeSendsOnceAMinute() async throws {
        let phone = try TestPhone()
        phone.device.with { $0?.lowPower = true }
        try await phone.signIn()
        await phone.walk(1)
        let before = phone.server.attempts
        for _ in 0..<11 { await phone.walk(1) }
        XCTAssertEqual(phone.server.attempts, before)
        await phone.walk(1)
        XCTAssertEqual(phone.server.attempts, before + 1)
    }

    func testAPhoneAtRestStillSaysItIsThere() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let before = phone.server.attempts
        phone.time.advance(200)
        await phone.wake()
        XCTAssertEqual(phone.server.attempts, before)
        phone.time.advance(50)
        await phone.wake()
        XCTAssertEqual(phone.server.attempts, before + 1)
        XCTAssertEqual(phone.server.calls.last?.points, [])
    }

    // MARK: The app closing, long backlogs and full disks

    func testTheAppClosingHalfwayLosesNothingAndRepeatsNothing() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.none)
        let first = await phone.walk(120)
        phone.server.set(.good)
        phone.server.state.with { $0.script = [.good, .good, .answerLost, .none] }
        await phone.wake(.connection)
        XCTAssertLessThan(phone.server.stored().count, 120)
        try phone.restart()
        let second = await phone.walk(5, tell: false)
        try await phone.signIn()
        await phone.pass(60)
        XCTAssertEqual(phone.server.stored(), Set(first + second))
        XCTAssertEqual(phone.server.state.with { $0.arrivals.count }, 125)
        let status = await phone.status()
        XCTAssertEqual(status.waiting, 0)
    }

    func testAMonthOfflineArrivesInFullAndTheNewestNeverWaitsForIt() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.none)
        await phone.walk(45_000)
        phone.server.set(.good)
        let before = phone.server.attempts
        await phone.engine.wake(.connection)
        await eventually("part of the backlog") { phone.server.stored().count > 500 }
        let fresh = phone.feed.save(at: phone.time.now.addingTimeInterval(1))
        let already = phone.server.state.with { $0.arrivals.count }
        await phone.engine.finishCurrentRound()
        let place = phone.server.state.with { $0.arrivals.firstIndex(of: fresh)! }
        XCTAssertLessThanOrEqual(place, already + 200, "It goes with one of the next requests")
        XCTAssertEqual(phone.server.stored().count, 45_001)
        XCTAssertLessThan(phone.server.attempts - before, 460)
        let largest = phone.server.calls.map(\.points.count).max()
        XCTAssertEqual(largest, 100)
    }

    func testAFullDiskKeepsTheBookmarkAndStillSendsWhatItHas() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.none)
        let first = await phone.walk(20)
        let pages = try await phone.outbox.pages()
        try await phone.outbox.limit(pages: pages)
        let second = await phone.walk(400)
        phone.server.set(.good)
        await phone.wake(.connection)
        XCTAssertTrue(phone.server.stored().isSuperset(of: first))
        try await phone.outbox.limit(pages: 1_000_000)
        await phone.pass(310)
        XCTAssertEqual(phone.server.stored(), Set(first + second))
        let status = await phone.status()
        XCTAssertEqual(status.state, .upToDate)
    }

    func testHistoryThatCannotBeReadYetIsNotSkipped() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.feed.state.with { $0.broken = true }
        let ids = await phone.walk(3)
        let status = await phone.status()
        XCTAssertEqual(status.state, .storageProblem)
        phone.feed.state.with { $0.broken = false }
        await phone.wake(.opened)
        XCTAssertEqual(phone.server.stored(), Set(ids))
    }

    func testADamagedQueueIsReplaced() async throws {
        let phone = try TestPhone()
        try Data(repeating: 7, count: 8_192).write(to: phone.file)
        try? FileManager.default.removeItem(atPath: phone.file.path + "-wal")
        try? FileManager.default.removeItem(atPath: phone.file.path + "-shm")
        try phone.restart()
        try await phone.signIn()
        let ids = await phone.walk(2)
        XCTAssertEqual(phone.server.stored(), Set(ids))
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.file.path + ".damaged"))
    }

    func testAReplacedHistoryStartsOver() async throws {
        let phone = try TestPhone()
        await phone.walk(50, tell: false)
        try await phone.signIn()
        phone.feed.state.with { $0 = TestFeed.State() }
        let ids = await phone.walk(3)
        XCTAssertEqual(phone.server.stored(), Set(ids))
    }

    // MARK: Locations the server can't take

    func testOneBadLocationDoesNotBlockTheOthers() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let bad = UUID()
        phone.server.state.with { $0.answers[bad] = "invalid" }
        phone.feed.save(at: phone.time.now, id: bad)
        let ids = await phone.walk(3)
        XCTAssertEqual(phone.server.stored(), Set(ids))
        let status = await phone.status()
        XCTAssertEqual(status.waiting, 0)
        XCTAssertEqual(status.setAside, 1)
    }

    func testNumbersThatCannotBeWrittenDoNotBlockTheOthers() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let odd = UUID()
        phone.feed.state.with {
            $0.saved.append(SavedPoint(sequence: 1, point: LocationPoint(id: UUID(), observedAt: start, latitude: .nan, longitude: 1, horizontalAccuracy: 1)))
            $0.saved.append(SavedPoint(sequence: 2, point: LocationPoint(id: odd, observedAt: start, latitude: 1, longitude: 1, horizontalAccuracy: 1, speed: .infinity)))
            $0.last = 2
        }
        let ids = await phone.walk(1)
        XCTAssertEqual(phone.server.stored(), Set(ids + [odd]))
    }

    func testALocationFromTheFutureIsHeldAndTriedAgain() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let early = phone.feed.save(at: phone.time.now.addingTimeInterval(1_000))
        phone.server.state.with { $0.answers[early] = "future" }
        await phone.wake()
        let before = phone.server.calls.filter { $0.points.contains(early) }.count
        XCTAssertEqual(before, 1)
        phone.server.state.with { $0.answers[early] = nil }
        await phone.pass(600, step: 50)
        XCTAssertFalse(phone.server.stored().contains(early))
        await phone.pass(200, step: 50)
        XCTAssertTrue(phone.server.stored().contains(early))
    }

    func testTooLargeRequestsGetSmaller() async throws {
        let phone = try TestPhone()
        phone.server.state.with { $0.largestBatch = 3 }
        try await phone.signIn()
        phone.server.set(.none)
        let ids = await phone.walk(40)
        phone.server.set(.good)
        await phone.wake(.connection)
        XCTAssertEqual(phone.server.stored(), Set(ids))
    }

    func testAnAnswerFromANewerServerKeepsTheLocation() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let id = phone.feed.save(at: phone.time.now)
        phone.server.state.with { $0.answers[id] = "something_new" }
        await phone.wake()
        let status = await phone.status()
        XCTAssertEqual(status.waiting, 1)
    }

    // MARK: Signing in and out

    func testAnExpiredSignInIsRenewedOnce() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.state.with { $0.script = [.status(401)] }
        let ids = await phone.walk(2)
        XCTAssertEqual(phone.server.stored(), Set(ids))
        XCTAssertEqual(phone.tokens.state.with { $0.refreshes }, 1)
    }

    func testAnEndedSignInKeepsEverythingUntilTheNextOne() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.status(401))
        phone.tokens.state.with { $0.canRefresh = false }
        let ids = await phone.walk(4)
        var status = await phone.status()
        XCTAssertEqual(status.state, .needsSignIn)
        XCTAssertEqual(status.waiting, 4)
        let before = phone.server.attempts
        await phone.pass(200)
        XCTAssertEqual(phone.server.attempts, before)
        phone.server.set(.good)
        phone.tokens.state.with { $0.canRefresh = true }
        try await phone.signIn()
        XCTAssertEqual(phone.server.stored(), Set(ids))
        status = await phone.status()
        XCTAssertEqual(status.state, .upToDate)
    }

    func testTwoAccountsOnOnePhoneNeverMix() async throws {
        let phone = try TestPhone()
        phone.server.state.with { $0.sharing[ben] = [family] }
        try await phone.signIn(ana)
        phone.server.set(.none)
        let hers = await phone.walk(5)
        let unread = await phone.walk(5, tell: false) // Saved, but not in the queue yet.
        try await phone.engine.signedOut()
        let nobodys = await phone.walk(5)
        var status = await phone.status()
        XCTAssertEqual(status, SyncStatus())
        phone.server.set(.good)
        try await phone.signIn(ben)
        let his = await phone.walk(5)
        XCTAssertEqual(phone.server.stored(ben), Set(his))
        XCTAssertEqual(phone.server.stored(ana), [])
        status = await phone.status()
        XCTAssertEqual(status.waiting, 0, "One person never sees how much another has waiting")
        try await phone.engine.signedOut()
        try await phone.signIn(ana)
        XCTAssertEqual(phone.server.stored(ana), Set(hers + unread))
        XCTAssertTrue(phone.server.stored(ana).isDisjoint(with: nobodys))
        XCTAssertEqual(phone.server.stored(ben), Set(his))
    }

    func testSwitchingAccountsDoesNotWaitForTheOldOne() async throws {
        let phone = try TestPhone()
        phone.server.state.with { $0.sharing[ben] = [family] }
        try await phone.signIn(ana)
        phone.server.set(.stuck)
        let before = phone.server.attempts
        let hers = phone.feed.save(at: phone.time.now)
        await phone.engine.wake(.routine)
        await eventually("a stuck request") { phone.server.attempts > before }
        phone.server.set(.good)
        try await phone.signIn(ben) // Without signing out first.
        let his = await phone.walk(1)
        XCTAssertEqual(phone.server.stored(ben), Set(his))
        XCTAssertFalse(phone.server.stored(ana).contains(hers))
        try await phone.signIn(ana)
        XCTAssertEqual(phone.server.stored(ana), [hers])
    }

    func testATokenForSomeoneElseIsNeverUsed() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let before = phone.server.attempts
        phone.tokens.state.with { $0.wrong = ben }
        await phone.walk(3)
        XCTAssertEqual(phone.server.attempts, before)
        let status = await phone.status()
        XCTAssertEqual(status.state, .needsSignIn)
    }

    func testSigningOutStopsARequestInProgress() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.stuck)
        let before = phone.server.attempts
        phone.feed.save(at: phone.time.now)
        await phone.engine.wake(.routine)
        await eventually("a stuck request") { phone.server.attempts > before }
        try await phone.engine.signedOut()
        let status = await phone.status()
        XCTAssertEqual(status.state, .signedOut)
        await phone.pass(600)
        XCTAssertEqual(phone.server.attempts, before + 1)
    }

    // MARK: Sharing

    func testNothingLeavesThePhoneWhileNobodyCanSeeIt() async throws {
        let phone = try TestPhone()
        phone.server.state.with { $0.sharing = [:] }
        try await phone.signIn()
        let before = phone.server.attempts
        await phone.walk(50)
        await phone.pass(600)
        XCTAssertEqual(phone.server.attempts, before)
        try await phone.engine.setSharing(true, group: family)
        await phone.engine.finishCurrentRound()
        XCTAssertEqual(phone.server.stored(), [], "What came before stays private")
        let ids = await phone.walk(2)
        await phone.pass(30)
        XCTAssertEqual(phone.server.stored(), Set(ids))
    }

    func testTurningOffWorksOfflineAndIsToldBeforeAnythingElse() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.set(.none)
        let before = await phone.walk(3)
        try await phone.engine.setSharing(false, group: family)
        let after = await phone.walk(3)
        try phone.restart()
        let calls = phone.server.calls.count
        phone.server.set(.good)
        try await phone.signIn()
        XCTAssertEqual(phone.server.stored(), Set(before))
        XCTAssertTrue(phone.server.stored().isDisjoint(with: after))
        let order = phone.server.calls.dropFirst(calls).map(\.function).filter { $0 != "my_groups" }
        XCTAssertEqual(order, ["set_sharing", "record_locations"])
        let shared = try await phone.engine.sharedGroups()
        XCTAssertEqual(shared, [])
    }

    func testSharingWithASecondGroupKeepsSending() async throws {
        let phone = try TestPhone()
        phone.server.state.with { $0.sharing[ana] = [family, trip] }
        try await phone.signIn()
        try await phone.engine.setSharing(false, group: trip)
        await phone.engine.finishCurrentRound()
        let ids = await phone.walk(2)
        await phone.pass(30)
        XCTAssertEqual(phone.server.stored(), Set(ids))
    }

    func testAnEndedTripStopsSending() async throws {
        let phone = try TestPhone()
        phone.server.state.with { $0.sharing[ana] = [trip] }
        try await phone.signIn()
        await phone.walk(1)
        phone.server.state.with { $0.sharing[ana] = [] } // Someone else ended it.
        let late = phone.feed.save(at: phone.time.now.addingTimeInterval(30))
        phone.server.state.with { $0.answers[late] = "not_shared" }
        await phone.pass(30)
        await phone.wake()
        await phone.pass(30)
        await phone.wake()
        let shared = try await phone.engine.sharedGroups()
        XCTAssertEqual(shared, [])
        let before = phone.server.attempts
        await phone.walk(100)
        await phone.pass(600)
        XCTAssertEqual(phone.server.attempts, before)
    }

    func testARefusedSwitchDoesNotBlockTheQueue() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        phone.server.state.with { $0.refusal["set_sharing"] = "KSL08" }
        try await phone.engine.setSharing(true, group: trip)
        await phone.engine.finishCurrentRound()
        let ids = await phone.walk(1)
        await phone.pass(30)
        XCTAssertEqual(phone.server.stored(), Set(ids))
        let shared = try await phone.engine.sharedGroups()
        XCTAssertEqual(shared, [family])
    }

    func testAnOldAnswerDoesNotUndoANewSwitch() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let revision = await phone.outbox.sharingRevision
        try await phone.engine.setSharing(false, group: family)
        await phone.engine.finishCurrentRound()
        let old: [GroupSummary] = try Server.decode(JSONSerialization.data(withJSONObject: [groupJSON(family, sharing: true)]))
        await phone.engine.learned(old, account: ana, since: revision)
        let shared = try await phone.engine.sharedGroups()
        XCTAssertEqual(shared, [])
    }

    // MARK: Clearing history

    func testClearingHistoryDropsWhatWaitsAndDeletesTheServerCopyFirst() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        await phone.walk(3)
        phone.server.set(.none)
        await phone.walk(5)
        phone.feed.clear()
        let cleared = phone.time.now
        await phone.engine.historyCleared(at: cleared)
        await phone.engine.finishCurrentRound()
        var status = await phone.status()
        XCTAssertEqual(status.waiting, 0)
        let after = await phone.walk(2)
        phone.server.set(.good)
        await phone.wake(.connection)
        XCTAssertEqual(phone.server.stored(), Set(after))
        XCTAssertEqual(phone.server.state.with { $0.deletedUpTo[ana] }, cleared)
        status = await phone.status()
        XCTAssertEqual(status.state, .upToDate)
    }

    func testAClearIsNoticedWhenTheAppClosedBeforeHearingOfIt() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        await phone.walk(3)
        phone.feed.clear()
        let after = await phone.walk(2, tell: false)
        try phone.restart()
        try await phone.signIn()
        XCTAssertEqual(phone.server.stored(), Set(after))
        let time = phone.server.state.with { $0.deletedUpTo[ana]! }
        XCTAssertLessThan(time, start.addingTimeInterval(20))
        XCTAssertGreaterThan(time, start.addingTimeInterval(15))
    }

    // MARK: Last answers

    func testTheLastMapOpensOfflineAndIsForgottenOnSigningOutOrLeaving() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let groups = Groups(account: ana, server: phone.server.server, tokens: phone.tokens, outbox: phone.outbox, engine: phone.engine)
        _ = try await groups.all()
        phone.server.set(.none)
        do { _ = try await groups.all(); XCTFail("There is no connection") } catch { XCTAssertEqual(error as? SyncFailure, .unreachable) }
        var known = await groups.lastKnown()
        XCTAssertEqual(known?.map(\.id), [family])
        try await phone.engine.signedOut()
        known = await groups.lastKnown()
        XCTAssertNil(known)
        try await phone.outbox.remember(Data("[]".utf8), key: "groups", account: ana)
        known = await groups.lastKnown()
        XCTAssertNil(known, "An answer that comes in after signing out isn't kept")
    }

    // MARK: Everything at once

    func testNothingIsLostOrMixedUpInAStormOfTrouble() async throws {
        for seed in 1...40 {
            var random = Seeded(state: UInt64(seed))
            let phone = try TestPhone()
            phone.server.state.with { $0.sharing = [ana: [family], ben: [family]] }
            var expected: [UUID: Set<UUID>] = [ana: [], ben: []]
            var hidden: Set<UUID> = []
            var account = ana
            var sharing: [UUID: Bool] = [ana: true, ben: true]
            try await phone.signIn(account)
            for _ in 0..<60 {
                switch Int.random(in: 0..<12, using: &random) {
                case 0...4:
                    let ids = await phone.walk(Int.random(in: 1...30, using: &random), tell: Bool.random(using: &random))
                    if sharing[account]! { expected[account]!.formUnion(ids) } else { hidden.formUnion(ids) }
                case 5: phone.server.set([.none, .answerLost, .partial(2), .status(503), .status(200, body: "?")].randomElement(using: &random)!)
                case 6, 7:
                    phone.server.set(.good)
                    await phone.wake(.connection)
                case 8: await phone.pass(Double.random(in: 1...400, using: &random), step: 25)
                case 9:
                    try phone.restart()
                    try await phone.signIn(account)
                case 10:
                    phone.time.advance(1)
                    sharing[account]!.toggle()
                    try await phone.engine.setSharing(sharing[account]!, group: family)
                    if Bool.random(using: &random) { await phone.engine.finishCurrentRound() }
                    phone.time.advance(1)
                default:
                    // Signing in needs a connection. Until then it isn't known what the account shares.
                    try await phone.engine.signedOut()
                    phone.server.set(.good)
                    account = account == ana ? ben : ana
                    try await phone.signIn(account)
                }
            }
            phone.server.set(.good)
            for person in [ana, ben, ana] {
                try await phone.engine.signedOut()
                try await phone.signIn(person)
                await phone.pass(310)
            }
            for person in [ana, ben] {
                let stored = phone.server.stored(person)
                XCTAssertEqual(expected[person]!.subtracting(stored).count, 0, "Lost, seed \(seed)")
                XCTAssertEqual(stored.intersection(hidden).count, 0, "Not meant to be shared, seed \(seed)")
                XCTAssertEqual(stored.subtracting(expected[person]!).count, 0, "Someone else's, seed \(seed)")
            }
        }
    }

    // MARK: Small things

    func testReadsEveryDateTheDatabaseWrites() {
        let second = Date(timeIntervalSince1970: 1_800_000_000)
        for (text, fraction) in [
            ("2027-01-15T08:00:00+00:00", 0), ("2027-01-15T08:00:00.5+00:00", 0.5), ("2027-01-15T08:00:00.123456+00:00", 0.123456),
            ("2027-01-15T08:00:00.123Z", 0.123), ("2027-01-15T10:00:00.25+02:00", 0.25)
        ] {
            XCTAssertEqual(ServerJSON.date(from: text)!.timeIntervalSince(second), fraction, accuracy: 0.000_01, text)
        }
        XCTAssertNil(ServerJSON.date(from: "yesterday"))
        let written = ServerJSON.string(from: second.addingTimeInterval(0.25))
        XCTAssertEqual(ServerJSON.date(from: written), second.addingTimeInterval(0.25))
    }

    func testSharingAllHistoryIsWrittenOut() async throws {
        let phone = try TestPhone()
        try await phone.signIn()
        let body = Locked("")
        let server = Server(url: URL(string: "https://server.invalid")!, publishableKey: "test") {
            body.with { [data = $0.httpBody!] in $0 = String(decoding: data, as: UTF8.self) }
            throw URLError(.notConnectedToInternet)
        }
        let groups = Groups(account: ana, server: server, tokens: phone.tokens, outbox: phone.outbox, engine: phone.engine)
        try? await groups.shareHistory(days: nil, with: family)
        XCTAssertTrue(body.current.contains("\"p_days\":null"), body.current)
    }
}

struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

extension Outbox {
    func pages() throws -> Int { Int(try probe("PRAGMA page_count").first?.integer(0) ?? 0) }
    func limit(pages: Int) throws { try probe("PRAGMA max_page_count = \(pages)") }
}
