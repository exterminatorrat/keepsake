import CoreLocation
import Foundation
import Testing
@testable import KeepsakeTracking

/// What happens when iOS ends, wakes or starves the app, and what the rest of the app can read afterwards.
@MainActor
struct TrackingRecoveryTests {
    /// Leaves behind what an app that iOS ended while recording leaves behind.
    private func interruptedRecording(_ fixture: Fixture, lastFix: TimeInterval? = -600) async throws -> TrackingIntent {
        let store = try #require(try await TrackingArchive.open(fixture.namespace, create: true))
        let intent = TrackingIntent(recordingID: UUID(), startedAt: .now.addingTimeInterval(-7200))
        try await store.enable(intent)
        let epoch = try await store.beginRecording(
            recordingID: intent.recordingID, expectedControlRevision: 0, operationID: UUID()
        ).epoch
        if let lastFix {
            let sample = Self.sample(intent.recordingID, at: .now.addingTimeInterval(lastFix))
            _ = try await store.appendBatch([sample], epoch: epoch, operationID: UUID(), now: .now)
        }
        await store.close()
        return intent
    }

    private static func sample(_ recordingID: UUID, at date: Date) -> RouteSample {
        var sample = RouteSample(
            recordingID: recordingID, observedAt: date, latitude: 0, longitude: 0, horizontalAccuracy: 5, isStationary: true
        )
        sample.tracking = TrackingEvidence(
            receivedAt: date, quality: .precise, movement: .stationary, confidence: .high,
            motionAssisted: true, breakBefore: nil, background: true, conservingPower: false
        )
        return sample
    }

    private func wait(_ seconds: Int = 20, until condition: () -> Bool) async -> Bool {
        for _ in 0..<(seconds * 20) {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    @Test(.timeLimit(.minutes(1)))
    func relaunchShowsTheLastPlaceAndKeepsWatchForMovement() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        _ = try await interruptedRecording(fixture)
        let source = Feed(), anchors = Anchors()
        let service = await fixture.service(Permission(.always), source, anchors: anchors)
        #expect(!anchors.isArmed)
        await service.restore()
        try #require(service.state == .recording)
        await source.started()
        #expect(anchors.isArmed && anchors.center == nil)
        let position = try #require(service.position)
        #expect((595...660).contains(position.age(at: .now)))
        #expect(position.freshness(at: .now) == .recent)
        #expect(service.health.status == .waitingForLocation)
        #expect(await source.deliver())
        #expect(service.position?.freshness(at: .now) == .live)
        #expect(service.health.status == .recording)
        #expect(anchors.center != nil)
        await service.stop()
        #expect(!anchors.isArmed)
        #expect(service.health.status == .off)
    }

    @Test(.timeLimit(.minutes(1)))
    func aWakeFromIOSResumesAndSavesItsOwnFix() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let intent = try await interruptedRecording(fixture)
        let source = Feed(), anchors = Anchors()
        let service = await fixture.service(Permission(.always), source, anchors: anchors)
        let rough = try #require(Feed.fix(accuracy: 800).location)
        anchors.onWake?(WakeEvent(kind: .significantChange, location: rough))
        #expect(await wait { service.source.metrics.stored == 1 })
        // The fix that woke it is saved before the stream opens.
        await source.started()
        #expect(service.state == .recording && source.sessions == 1)
        #expect(service.source.metrics.wakes == 1)
        #expect(service.source.latest?.recordingID == intent.recordingID)
        #expect(service.position?.quality == .weak)
        #expect(service.position?.movement == .unknown)
        await service.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func aWakeNeverStartsWhatThePersonStopped() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = Feed(), anchors = Anchors()
        let service = await fixture.service(Permission(.always), source, anchors: anchors)
        await service.restore()
        await service.start()
        try #require(service.state == .recording)
        await source.started()
        await service.stop()
        anchors.onWake?(WakeEvent(kind: .leftArea, location: Feed.fix().location))
        _ = await wait(2) { service.state != .off }
        #expect(service.state == .off && source.sessions == 1 && !anchors.isArmed)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func startCutShortIsFinishedButAnOldPermitIsNot(_ neverBegan: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = try #require(try await TrackingArchive.open(fixture.namespace, create: true))
        let intent = TrackingIntent(recordingID: UUID(), startedAt: .now.addingTimeInterval(-5))
        try await store.enable(intent)
        if !neverBegan {
            let epoch = try await store.beginRecording(
                recordingID: intent.recordingID, expectedControlRevision: 0, operationID: UUID()
            ).epoch
            _ = try await store.stopRecording(epoch: epoch, expectedControlRevision: epoch.revision, operationID: UUID())
        }
        await store.close()
        let source = Feed()
        let service = await fixture.service(Permission(.always), source)
        await service.restore()
        #expect(service.state == (neverBegan ? .recording : .off))
        if neverBegan {
            await source.started()
            #expect(await source.deliver())
            #expect(service.source.latest?.recordingID == intent.recordingID)
            await service.stop()
        } else {
            #expect(source.sessions == 0)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [RouteStoreFaultPoint.beforeTransactionCommit, .afterTransactionCommit])
    func anUncertainSaveIsCheckedAndRecordingGoesOn(_ point: RouteStoreFaultPoint) async throws {
        let fault = OneFault(point)
        let fixture = try Fixture(fault: { try fault.check($0) })
        defer { fixture.remove() }
        let source = Feed()
        let service = await fixture.service(Permission(.always), source)
        await service.restore()
        await service.start()
        try #require(service.state == .recording)
        await source.started()
        #expect(await source.deliver())
        fault.arm()
        _ = await source.deliverAfterSignalLoss()
        #expect(fault.hasFired)
        #expect(await wait { service.state != .recording })
        #expect(await wait { service.state == .recording })
        #expect(await wait { source.active == 1 })
        #expect(await source.deliverAfterSignalLoss())
        let rows = try await service.savedSamples(after: 0, limit: 50)
        #expect(Set(rows.map(\.sample.id)).count == rows.count)
        #expect(rows.count >= 2 && rows.last?.sample == service.source.latest)
        await service.stop()
        #expect(service.state == .off)
    }

    @Test(.timeLimit(.minutes(1)))
    func savedRowsKeepTheirOrderAcrossClear() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = Feed()
        let service = await fixture.service(Permission(.always), source)
        await service.restore()
        #expect(try await service.savedSamples(after: 0, limit: 10).isEmpty)
        #expect(try await service.savedState() == SavedState(lastSequence: 0, clearedThroughSequence: 0))
        await service.start()
        try #require(service.state == .recording)
        await source.started()
        var events = service.savedEvents().makeAsyncIterator()
        for _ in 0..<3 {
            #expect(await source.deliverAfterSignalLoss())
            #expect(await events.next() == .saved)
        }
        let first = try await service.savedSamples(after: 0, limit: 2)
        let rest = try await service.savedSamples(after: try #require(first.last).sequence, limit: 10)
        let sequences = (first + rest).map(\.sequence)
        #expect(first.count == 2 && rest.count == 1)
        #expect(zip(sequences, sequences.dropFirst()).allSatisfy { $0 < $1 })
        let last = try #require(sequences.last)
        #expect(try await service.lastSavedSequence() == last)
        #expect(try await service.savedSamples(after: last, limit: 10).isEmpty)

        await service.stop()
        try await service.clearHistory()
        guard case .cleared = await events.next() else {
            Issue.record("Clearing must be announced")
            return
        }
        #expect(service.position == nil)
        #expect(try await service.savedState() == SavedState(lastSequence: last, clearedThroughSequence: last))
        #expect(try await service.savedSamples(after: 0, limit: 10).isEmpty)
        await service.start()
        try #require(service.state == .recording)
        await source.started()
        #expect(await source.deliver())
        let next = try await service.savedSamples(after: last, limit: 10)
        #expect(next.count == 1 && next.allSatisfy { $0.sequence > last })
        await service.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func freshFixIsSavedEvenWhenNothingMoved() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = Feed()
        let service = await fixture.service(Permission(.always), source)
        await service.restore()
        #expect(await service.freshFix(timeout: .seconds(1)) == nil)
        await service.start()
        try #require(service.state == .recording)
        await source.started()
        #expect(await source.deliver())
        #expect(await source.deliver())
        #expect(service.source.metrics.stored == 1)
        let asked = Task { await service.freshFix(timeout: .seconds(20)) }
        for _ in 0..<100 where service.source.metrics.stored == 1 {
            await Task.yield()
            _ = await source.deliver()
        }
        let fix = try #require(await asked.value)
        #expect(fix == service.source.latest && service.source.metrics.stored == 2)
        await service.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func dayIsReadFromStorage() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let today = calendar.startOfDay(for: .now)
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let store = try #require(try await TrackingArchive.open(fixture.namespace, create: true))
        let intent = TrackingIntent(recordingID: UUID(), startedAt: yesterday)
        try await store.enable(intent)
        let epoch = try await store.beginRecording(
            recordingID: intent.recordingID, expectedControlRevision: 0, operationID: UUID()
        ).epoch
        let samples = (0...30).map { Self.sample(intent.recordingID, at: yesterday.addingTimeInterval(36_000 + Double($0) * 120)) }
        _ = try await store.appendBatch(samples, epoch: epoch, operationID: UUID(), now: .now)
        try await store.disable()
        _ = try await store.stopRecording(epoch: epoch, expectedControlRevision: epoch.revision, operationID: UUID())
        await store.close()

        let service = await fixture.service(Permission(.always), Feed())
        await #expect(throws: RouteStoreError.storeClosed) { try await service.day(containing: yesterday, calendar: calendar) }
        await service.restore()
        try #require(service.state == .off)
        let day = try await service.day(containing: yesterday.addingTimeInterval(50_000), calendar: calendar)
        let stay = try #require(day.stays.first)
        #expect(day.stays.count == 1 && day.trips.isEmpty && day.totals.places == 1)
        #expect(stay.end.timeIntervalSince(stay.start) == 3600)
        #expect(try await service.day(containing: today.addingTimeInterval(-200_000), calendar: calendar).items.isEmpty)
        #expect(try await service.days(last: 5, calendar: calendar) == [yesterday])
    }

    @Test func aFullPhoneKeepsRecordingOnTheSpaceSetAside() async throws {
        let phone = FullPhone()
        let fixture = try Fixture { try phone.check($0) }
        defer { fixture.remove() }
        let spare = fixture.namespace.root.appendingPathComponent("spare.space")
        phone.spare = spare.path
        _ = try await interruptedRecording(fixture)
        #expect(try spare.resourceValues(forKeys: [.fileSizeKey]).fileSize == 8 << 20)
        // The store still opens with the extra file beside it.
        let store = try #require(try await TrackingArchive.open(fixture.namespace, create: false))
        let epoch = try #require(try await store.readControl().activeEpoch)
        phone.isFull = true
        for second in 1...3 {
            let sample = Self.sample(epoch.recordingID, at: .now.addingTimeInterval(Double(second) * 60 - 300))
            let receipt = try await store.appendBatch([sample], epoch: epoch, operationID: UUID(), now: .now)
            #expect(receipt.items.first?.disposition == .stored)
        }
        #expect(!FileManager.default.fileExists(atPath: spare.path))
        phone.isFull = false
        _ = try await store.prune(now: .now)
        #expect(FileManager.default.fileExists(atPath: spare.path))
        #expect(try await store.readSaved(after: 0, limit: 10, now: .now).items.count == 4)
        await store.close()
    }
}

/// No room for anything as long as the spare file is there.
private final class FullPhone: @unchecked Sendable {
    var isFull = false
    var spare = ""

    func check(_ point: RouteStoreFaultPoint) throws {
        guard isFull, point == .beforeTransactionWrite, FileManager.default.fileExists(atPath: spare) else { return }
        throw RouteStoreError.insufficientSpace
    }
}

/// Fails one storage step on demand, like a full disk or an ended process would.
private final class OneFault: @unchecked Sendable {
    private struct Failure: Error {}
    private let lock = NSLock()
    private let point: RouteStoreFaultPoint
    private var isArmed = false
    private var fired = false

    init(_ point: RouteStoreFaultPoint) { self.point = point }

    var hasFired: Bool { lock.withLock { fired } }

    func arm() { lock.withLock { isArmed = true } }

    func check(_ reached: RouteStoreFaultPoint) throws {
        try lock.withLock {
            guard isArmed, reached == point else { return }
            isArmed = false
            fired = true
            throw Failure()
        }
    }
}
