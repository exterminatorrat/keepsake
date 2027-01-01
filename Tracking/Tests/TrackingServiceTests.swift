import CoreLocation
import Foundation
import Testing
@testable import KeepsakeTracking

@MainActor
struct TrackingServiceTests {
    @Test func gapSummaryKeepsWorstOutlierWithoutUnboundedHistory() {
        var metrics = TrackingMetrics()
        #expect(metrics.p95MovingGap == nil)
        for _ in 0..<19 { metrics.recordMovingGap(4.4) }
        metrics.recordMovingGap(900)
        #expect(metrics.p95MovingGap == 5)
        #expect(metrics.worstMovingGap == 900)
        metrics.recordMovingGap(901)
        #expect(metrics.p95MovingGap == 601)
    }

    @Test(.timeLimit(.minutes(1)))
    func permissionIsNotConsentAndStopSurvivesReopen() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let client = Permission(.notDetermined)
        let source = Feed()
        let service = await fixture.service(client, source)
        await service.restore()
        #expect(service.state == .off)
        #expect(client.requests == 0)
        await service.start()
        #expect(client.requests == 1)
        client.change(.whileInUse)
        await service.start()
        #expect(client.requests == 2)
        client.change(.always)
        #expect(source.sessions == 0)
        await service.start()
        try #require(service.state == .recording)
        await source.started()
        #expect(service.state == .recording)
        await service.restore()
        #expect(source.sessions == 1)
        #expect(await source.deliver())
        #expect(service.source.metrics.stored == 1)
        let first = try await service.history(from: .distantPast, to: .distantFuture)
        let item = try #require(first.items.first)
        #expect(item.sample.tracking?.quality == .precise)
        #expect(item.sample.tracking?.breakBefore == .start)
        let old = try #require(source.receiver)
        let transient = RecorderLocationUpdate(location: nil, stationary: false, sessionBlocked: true)
        #expect(await old(transient))
        #expect(service.source.unavailable)
        #expect(await source.deliver())
        #expect(service.source.latest?.tracking?.breakBefore == .signalLoss)
        #expect(source.sessions == 1)
        await service.stop()
        #expect(service.state == .off)
        #expect(source.active == 0)
        await service.start()
        try #require(service.state == .recording)
        await source.started()
        #expect(await old(Feed.fix()) == false)
        #expect(await source.deliver())
        await service.stop()
        let page = try await service.history(from: .distantPast, to: .distantFuture)
        #expect(page.items.count == 3)
        #expect(page.items.first?.epoch.recordingID != page.items.last?.epoch.recordingID)
        try await service.clearHistory()
        let cleared = try await service.history(from: .distantPast, to: .distantFuture)
        #expect(cleared.items.isEmpty)
        #expect(service.source.latest == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func restoresOnlyMatchingDurableIntent(_ armed: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = try #require(try await TrackingArchive.open(fixture.namespace, create: true))
        let intent = TrackingIntent(recordingID: UUID(), startedAt: .now.addingTimeInterval(-40))
        try await store.enable(intent)
        let receipt = try await store.beginRecording(
            recordingID: intent.recordingID, expectedControlRevision: 0, operationID: UUID()
        )
        if !armed { try await store.disable() }
        await store.close()
        let source = Feed()
        let client = Permission(.always)
        let service = await fixture.service(client, source)
        await service.restore()
        if armed {
            try #require(service.state == .recording)
            await source.started()
            #expect(await source.deliver())
            let page = try await service.history(from: .distantPast, to: .distantFuture)
            let item = try #require(page.items.first)
            #expect(item.epoch.recordingID == intent.recordingID)
            #expect(item.epoch.revision > receipt.epoch.revision)
            #expect(item.sample.tracking?.breakBefore == .resumed)
            client.change(.denied)
            #expect(service.state == .interrupted)
            #expect(await source.deliver() == false)
        } else {
            #expect(source.sessions == 0)
            #expect(service.state == .unconfirmed)
        }
        await service.stop()
        #expect(service.state == .off)
        #expect(source.active == 0)
        #expect(client.requests == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func streamFailureRejoinsOnceWithoutOverlappingCollectors() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = Feed()
        let platform = Platform()
        let service = await fixture.service(Permission(.always), source, platform: platform)
        await service.restore()
        await service.start()
        try #require(service.state == .recording)
        await source.started()
        source.finish()
        await source.started()
        #expect(source.sessions == 2)
        #expect(source.peak == 1)
        #expect(service.state == .recording)
        #expect(platform.backgroundSessions == 1)
        #expect(await source.deliver())
        #expect(service.source.latest?.tracking?.breakBefore == .resumed)
        await service.stop()
        #expect(source.active == 0)
    }

    @Test func reportReadsPersistedPagesWithoutSharingLocations() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = try #require(try await TrackingArchive.open(fixture.namespace, create: true))
        let now = Date.now
        let start = now.addingTimeInterval(-1000)
        let id = UUID()
        try await store.enable(TrackingIntent(recordingID: id, startedAt: start))
        let epoch = try await store.beginRecording(recordingID: id, expectedControlRevision: 0, operationID: UUID()).epoch
        for batch in 0..<3 {
            var rows: [RouteSample] = []
            for index in 0..<48 {
                let n = batch * 48 + index
                let date = start.addingTimeInterval(Double(n + (n >= 128 ? 90 : 0)))
                var sample = RouteSample(
                    recordingID: id, observedAt: date, latitude: 12.345678, longitude: -23.456789,
                    horizontalAccuracy: 5, isStationary: false
                )
                sample.tracking = TrackingEvidence(
                    receivedAt: date, quality: .precise, movement: .walking, confidence: .high,
                    motionAssisted: true, breakBefore: n == 128 ? .resumed : nil,
                    background: true, conservingPower: false
                )
                rows.append(sample)
            }
            _ = try await store.appendBatch(rows, epoch: epoch, operationID: UUID(), now: now)
        }
        _ = try await store.reopen()
        let report = try await TrackingReport.load(from: store, days: 7, now: now)
        #expect(report.saved == 144)
        #expect(report.sessions == 1)
        #expect(report.trips == 2)
        #expect(report.gaps == 1 && report.longestGap == 91)
        let text = report.text(build: "3")
        #expect(text.contains("resumed 1") && text.contains("walking 144"))
        #expect(!text.contains(id.uuidString) && !text.contains("12.345678") && !text.contains("-23.456789"))
        #expect(!text.contains(start.ISO8601Format()))
        let empty = try await TrackingReport.load(from: store, days: 7, now: now.addingTimeInterval(8 * 86400))
        #expect(empty.saved == 0)
        await store.close()
    }

    @Test func pagedStorageSurvivesReopenAndRejectsEvidenceSubstitution() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = try #require(try await TrackingArchive.open(fixture.namespace, create: true))
        let start = Date.now.addingTimeInterval(-600)
        let id = UUID()
        try await store.enable(TrackingIntent(recordingID: id, startedAt: start))
        let epoch = try await store.beginRecording(recordingID: id, expectedControlRevision: 0, operationID: UUID()).epoch
        for batch in 0..<3 {
            let rows = (0..<64).map { index in
                let date = start.addingTimeInterval(Double(64 * batch + index))
                var sample = RouteSample(
                    recordingID: id, observedAt: date, latitude: 0, longitude: 0, horizontalAccuracy: 5, isStationary: true
                )
                sample.tracking = TrackingEvidence(
                    receivedAt: date, quality: .precise, movement: .stationary, confidence: .high,
                    motionAssisted: true, breakBefore: nil, background: true, conservingPower: false
                )
                return sample
            }
            let operation = UUID()
            let receipt = try await store.appendBatch(rows, epoch: epoch, operationID: operation, now: .now)
            #expect(receipt.items.allSatisfy { $0.disposition == .stored })
            var changed = rows
            changed[0].tracking = nil
            await #expect(throws: CapturePersistenceError.operationConflict) {
                try await store.appendBatch(changed, epoch: epoch, operationID: operation, now: .now)
            }
        }
        _ = try await store.reopen()
        let now = Date.now
        let interval = CapturePageInterval(start: start, end: now)
        let page = try await store.readPage(interval: interval, now: now, limit: 128, cursor: nil)
        let next = try #require(page.nextCursor)
        let tail = try await store.readPage(interval: interval, now: now, limit: 128, cursor: next)
        #expect(page.items.count == 128)
        #expect(tail.items.count == 64)
        #expect(tail.items.last?.sample.tracking?.movement == .stationary)
        var timeline = MovementTimeline()
        let firstIntervals = timeline.consume(page)
        let lastIntervals = timeline.consume(tail)
        #expect(firstIntervals.isEmpty && lastIntervals.isEmpty)
        #expect(timeline.current?.observations == 192)
        try await store.disable()
        _ = try await store.stopRecording(epoch: epoch, expectedControlRevision: epoch.revision, operationID: UUID())
        _ = try await store.reopen()
        #expect(try await store.readControl().activeEpoch == nil)
        #expect(try await store.intent() == nil)
        await store.close()
    }
}

struct Fixture {
    let namespace: PilotNamespace

    init(fault: @escaping @Sendable (RouteStoreFaultPoint) throws -> Void = { _ in }) throws {
        let root = try PilotNamespace(systemApplicationSupport: FileManager.default.temporaryDirectory).support
            .appendingPathComponent("Tracking-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        #if targetEnvironment(simulator)
        let seams = RouteStoreSeams(
            protectAndVerify: { url, item in
                try RouteStoreFiles.protectAndVerify(url, as: item, readProtection: { _ in .completeUntilFirstUserAuthentication })
            },
            fault: fault,
            readProtection: { _ in .completeUntilFirstUserAuthentication }
        )
        #else
        let seams = RouteStoreSeams(fault: fault)
        #endif
        namespace = PilotNamespace(support: root, profileID: UUID(), seams: seams, profile: .tracking)
    }

    func remove() {
        do { try FileManager.default.removeItem(at: namespace.support) }
        catch { Issue.record("Could not remove the isolated synthetic fixture") }
    }

    @MainActor
    func service(
        _ client: Permission, _ source: Feed, anchors: Anchors? = nil, platform: Platform? = nil
    ) async -> TrackingService {
        let observer = LocationAuthorizationObserver(authorizationClient: client, servicesStatusSource: Services())
        while !observer.servicesEnabled && !Task.isCancelled { await Task.yield() }
        return TrackingService(
            observer: observer, upstream: source, platform: platform ?? Platform(),
            openArchive: { try await TrackingArchive.open(namespace, create: $0) },
            anchors: anchors ?? Anchors(), servicesEnabled: { true }, foreground: { true }
        )
    }
}

struct Services: LocationServicesStatusSource {
    func servicesEnabled() async -> Bool { true }
}

@MainActor
final class Permission: LocationAuthorizationClient {
    var authorization: LocationAuthorization
    let fullAccuracy = true
    var requests = 0
    var onChange: (() -> Void)?
    init(_ value: LocationAuthorization) { authorization = value }
    func requestWhenInUseAuthorization() { requests += 1 }
    func requestAlwaysAuthorization() { requests += 1 }
    func change(_ value: LocationAuthorization) {
        authorization = value
        onChange?()
    }
}

@MainActor
final class Feed: RecorderLocationUpdateSource {
    private let launches = AsyncStream<Void>.makeStream()
    private var end: AsyncStream<Void>.Continuation?
    var receiver: (@MainActor (RecorderLocationUpdate) async -> Bool)?
    var active = 0
    var peak = 0
    var sessions = 0

    func collect(_ receive: @escaping @MainActor (RecorderLocationUpdate) async -> Bool) async throws {
        let pair = AsyncStream<Void>.makeStream()
        end = pair.continuation
        receiver = receive
        active += 1
        peak = max(peak, active)
        sessions += 1
        launches.continuation.yield()
        defer { active -= 1 }
        for await _ in pair.stream {}
    }

    func started() async {
        for await _ in launches.stream { return }
    }

    func finish() { end?.finish() }

    static func fix(accuracy: Double = 5) -> RecorderLocationUpdate {
        RecorderLocationUpdate(
            location: CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: .now
            ),
            stationary: false
        )
    }

    func deliver() async -> Bool { await receiver?(Self.fix()) ?? false }

    /// The first fix after lost signal is always saved, so this adds one row without moving anywhere.
    func deliverAfterSignalLoss() async -> Bool {
        _ = await receiver?(RecorderLocationUpdate(location: nil, stationary: false, sessionBlocked: true))
        return await deliver()
    }
}

@MainActor
final class Anchors: WakeAnchoring {
    var onWake: ((WakeEvent) -> Void)?
    private(set) var isArmed = false
    private(set) var center: CLLocationCoordinate2D?

    func arm(around center: CLLocationCoordinate2D?) {
        isArmed = true
        if let center { self.center = center }
    }

    func disarm() {
        isArmed = false
        center = nil
    }
}

@MainActor
final class Platform: RecorderRuntimePlatform {
    private(set) var backgroundSessions = 0

    func makeBackgroundActivityHandle() -> any RecorderBackgroundActivityHandle {
        backgroundSessions += 1
        return Handle()
    }

    func makeServiceSessionHandle() -> any RecorderServiceSessionHandle { Handle() }
}

@MainActor
final class Handle: RecorderServiceSessionHandle, RecorderBackgroundActivityHandle {
    func invalidate() {}
    func collectDiagnostics(_ receive: @escaping @MainActor (RecorderServiceDiagnostic) async -> Void) async throws {
        try await Task.sleep(for: .seconds(120))
    }
}
