import CoreLocation
import Darwin
import Foundation
import Synchronization
import Testing
@testable import KeepsakeRecorderPilot

@MainActor
struct RecorderPilotTests {
    @Test(.timeLimit(.minutes(1)))
    func launchAndPermissionGrantDoNotStartCapture() async throws {
        let fixture = try Fixture(authorization: .notDetermined)
        defer { fixture.remove() }
        let pilot = fixture.pilot

        await pilot.foregroundBecameActive()
        #expect(pilot.phase == .idle)
        #expect(fixture.namespaceCalls == 0)
        #expect(fixture.authorizationFactories == 0)
        #expect(fixture.runtimeFactories == 0)
        #expect(fixture.authorization.requests == 0)

        fixture.protectedDataAvailable = false
        await pilot.start()
        #expect(pilot.phase == .unlockRequired)
        #expect(fixture.namespaceCalls == 0)
        #expect(fixture.authorizationFactories == 0)
        fixture.protectedDataAvailable = true

        await pilot.start()
        #expect(pilot.phase == .permissionRequested)
        #expect(fixture.authorization.requests == 1)
        fixture.authorization.grantWhileInUse()
        await pilot.foregroundBecameActive()
        #expect(!fixture.source.started)
        #expect(fixture.platform.backgroundStarts == 0)
        #expect(fixture.runtimeFactories == 0)
        #expect(try !fixture.namespace.hasClaim())

        await pilot.start()
        try #require(pilot.phase == .waiting)
        await pilot.stop()
        #expect(pilot.phase == .stopped)
        #expect(fixture.authorization.requests == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func startAndStopUseOneOwnerAndOnlyStoredReceiptsAdvanceEvidence() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let pilot = fixture.pilot
        await pilot.start()
        try #require(pilot.phase == .waiting)
        #expect(pilot.lastConfirmedSaveAt == nil)
        await fixture.source.waitUntilStarted()
        try #require(fixture.source.started)
        #expect(fixture.platform.backgroundStarts == 1)
        #expect(fixture.platform.alwaysStarts == 0)

        let update = fixture.update()
        let firstAccepted = await fixture.source.deliver(update)
        #expect(firstAccepted)
        #expect(pilot.phase == .received)
        #expect(pilot.savedCount == 1)
        #expect(pilot.receivedCount == 1)
        #expect(pilot.lastSavedFixAt == Fixture.now.addingTimeInterval(-1))
        #expect(pilot.lastConfirmedSaveAt == Fixture.now)
        #expect(pilot.backgroundSavedCount == 0)
        let duplicateAccepted = await fixture.source.deliver(update)
        #expect(duplicateAccepted)
        #expect(pilot.receivedCount == 2)
        #expect(pilot.savedCount == 1)
        fixture.isBackground = true
        let backgroundAccepted = await fixture.source.deliver(fixture.update(secondsBeforeNow: 0))
        #expect(backgroundAccepted)
        #expect(pilot.savedCount == 2)
        #expect(pilot.backgroundSavedCount == 1)
        #expect(pilot.lastBackgroundSaveAt == Fixture.now)
        fixture.isBackground = false

        await pilot.stop()
        #expect(fixture.source.ended)
        #expect(fixture.platform.handle.invalidated)
        #expect(pilot.phase == .stopped)
        let staleAccepted = await fixture.source.deliver(fixture.update(secondsBeforeNow: 0))
        #expect(!staleAccepted)
        await pilot.start()
        #expect(fixture.platform.backgroundStarts == 1)
        #expect(pilot.savedCount == 2)
        let reopened = try await fixture.namespace.openClaimed()
        #expect(reopened.store.accountUUID == PilotNamespace.localProfileID)
        let control = try await reopened.store.persistence.readControl()
        #expect(control.activeEpoch == nil)
        #expect(control.lastControlReceipt?.kind == .stop)
        await reopened.store.close()
    }

    @Test(.timeLimit(.minutes(1)))
    func postCommitFaultDoesNotExposeUncertainEvidenceOrAllowNewCapture() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let pilot = fixture.pilot
        await pilot.start()
        try #require(pilot.phase == .waiting)
        await fixture.source.waitUntilStarted()
        try #require(fixture.source.started)
        let firstAccepted = await fixture.source.deliver(fixture.update())
        #expect(firstAccepted)
        #expect(pilot.savedCount == 1)

        fixture.commitFault.armed.withLock { $0 = true }
        let nextAccepted = await fixture.source.deliver(fixture.update(secondsBeforeNow: 0))
        #expect(!nextAccepted)
        #expect(pilot.phase == .uncertain)
        #expect(pilot.savedCount == 0)
        #expect(pilot.lastConfirmedSaveAt == nil)
        await pilot.start()
        #expect(!pilot.phase.canPrepare)
        #expect(!pilot.phase.canStop)
        #expect(fixture.platform.backgroundStarts == 1)
        let teardownCompleted = await pilot.waitForFailureTeardown()
        #expect(teardownCompleted)
        #expect(fixture.source.ended)
        try fixture.verifyStoreClosed()
        #expect(pilot.phase == .uncertain)
    }

    @Test(.timeLimit(.minutes(1)))
    func relaunchOffersOnlyExplicitStopForAnInterruptedSession() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let bound = try await fixture.namespace.reserve()
        _ = try await bound.store.persistence.beginRecording(
            recordingID: UUID(), expectedControlRevision: 0, operationID: UUID()
        )
        await bound.store.close()
        let pilot = fixture.pilot
        await pilot.foregroundBecameActive()
        #expect(pilot.phase == .idle)
        await pilot.checkPrevious()
        #expect(pilot.phase == .interrupted)
        #expect(fixture.authorizationFactories == 0)
        #expect(fixture.platform.backgroundStarts == 0)
        #expect(!fixture.source.started)
        #expect(pilot.lastConfirmedSaveAt == nil)
        await pilot.stop()
        #expect(pilot.phase == .stopped)
    }

    @Test(.timeLimit(.minutes(1)))
    func claimedStoreWithoutVerifiedIntentCannotBeUsedForAnotherAttempt() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let bound = try await fixture.namespace.reserve()
        await bound.store.close()
        let pilot = fixture.pilot
        await pilot.start()
        #expect(pilot.phase == .uncertain)
        #expect(!pilot.phase.canPrepare)
        #expect(!pilot.phase.canStop)
        #expect(fixture.authorizationFactories == 0)
        #expect(fixture.platform.backgroundStarts == 0)
        let teardownCompleted = await pilot.waitForFailureTeardown()
        #expect(teardownCompleted)
        #expect(!fixture.source.started)
        try fixture.verifyStoreClosed()
        #expect(pilot.phase == .uncertain)
    }

    @Test(.timeLimit(.minutes(1)))
    func changedProfileNeverOpensAnotherOwnerOrLegacyArchive() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let legacy = fixture.support
            .appendingPathComponent("Keepsake", isDirectory: true)
            .appendingPathComponent("route-history.jsonl")
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: false)
        let legacyBytes = Data("synthetic legacy sentinel".utf8)
        try legacyBytes.write(to: legacy)

        let bound = try await fixture.namespace.reserve()
        await bound.store.close()
        fixture.profileID = UUID()
        let pilot = fixture.pilot
        await pilot.start()
        #expect(pilot.phase == .profileUnavailable)
        #expect(pilot.profileDiagnostic?.code == "owner-proof/owner")
        #expect(fixture.authorizationFactories == 0)
        #expect(fixture.runtimeFactories == 0)
        #expect(pilot.lastConfirmedSaveAt == nil)
        #expect(try Data(contentsOf: legacy) == legacyBytes)
        #expect(try Data(contentsOf: fixture.namespace.claim) == Data(PilotNamespace.localProfileID.uuidString.lowercased().utf8))
        let foreignDirectory = fixture.namespace.root.appendingPathComponent("Keepsake", isDirectory: true)
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(fixture.profileID.uuidString.lowercased(), isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: foreignDirectory.path))
    }

    @Test(.timeLimit(.minutes(1)))
    func lostOwnerClaimImmediatelyHidesEvidenceAndBlocksRestart() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        fixture.source.holdExit = true
        defer { fixture.source.releaseExit() }
        let pilot = fixture.pilot
        await pilot.start()
        try #require(pilot.phase == .waiting)
        await fixture.source.waitUntilStarted()
        try #require(fixture.source.started)
        let accepted = await fixture.source.deliver(fixture.update())
        #expect(accepted)
        #expect(pilot.lastConfirmedSaveAt != nil)
        try FileManager.default.removeItem(at: fixture.namespace.claim)
        await pilot.foregroundBecameActive()
        #expect(pilot.phase == .profileUnavailable)
        #expect(pilot.lastConfirmedSaveAt == nil)
        let diagnostic = pilot.profileDiagnostic
        #expect(diagnostic?.code == "bound-recheck/path")
        let staleAccepted = await fixture.source.deliver(fixture.update(secondsBeforeNow: 0))
        #expect(!staleAccepted)
        await pilot.start()
        #expect(fixture.platform.backgroundStarts == 1)
        #expect(!pilot.phase.canPrepare)
        await fixture.source.waitUntilExitIsHeld()
        #expect(!fixture.source.ended)
        #expect(throws: RouteStoreError.lockUnavailable) {
            try fixture.verifyStoreClosed()
        }
        fixture.source.releaseExit()
        let teardownCompleted = await pilot.waitForFailureTeardown()
        #expect(teardownCompleted)
        #expect(fixture.source.ended)
        #expect(fixture.platform.handle.invalidated)
        try fixture.verifyStoreClosed()
        #expect(pilot.phase == .profileUnavailable)
        #expect(pilot.profileDiagnostic == diagnostic)
    }

    @Test(.timeLimit(.minutes(1)))
    func startDiagnosticsSeparatePrebindFaultFromExistingSplitNamespace() async throws {
        let fresh = try Fixture(failClaimProtection: true)
        defer { fresh.remove() }
        let first = fresh.pilot
        await first.start()
        #expect(first.phase == .profileUnavailable)
        #expect(first.profileDiagnostic?.code == "reserve-claim/protection")
        #expect(fresh.runtimeFactories == 0)
        #expect(FileManager.default.fileExists(atPath: fresh.namespace.claim.path))
        #expect(!FileManager.default.fileExists(atPath: fresh.namespace.root.path))

        let reopened = fresh.pilot
        await reopened.checkPrevious()
        #expect(reopened.phase == .profileUnavailable)
        #expect(reopened.profileDiagnostic?.code == "claim-check/claim-only")
        #expect(first.profileDiagnostic?.code == "reserve-claim/protection")
        #expect(fresh.runtimeFactories == 0)
        #expect(!FileManager.default.fileExists(atPath: fresh.namespace.root.path))

        let rootOnly = try Fixture()
        defer { rootOnly.remove() }
        let existing = try await rootOnly.namespace.reserve()
        await existing.store.close()
        try FileManager.default.removeItem(at: rootOnly.namespace.claim)
        let orphaned = rootOnly.pilot
        await orphaned.start()
        #expect(orphaned.phase == .profileUnavailable)
        #expect(orphaned.profileDiagnostic?.code == "claim-check/root-only")
        #expect(rootOnly.authorizationFactories == 0)
        #expect(rootOnly.runtimeFactories == 0)
        #expect(!FileManager.default.fileExists(atPath: rootOnly.namespace.claim.path))
    }

    @Test
    func trustedSystemAncestorAliasDoesNotBlockClaimCheck() throws {
        let fixture = try SupportAliasFixture()
        defer { fixture.remove() }

        #expect(throws: PilotDiagnostic(stage: .claimCheck, reason: .path)) {
            _ = try PilotNamespace(support: fixture.aliasedSupport).hasClaim()
        }
        let namespace = try fixture.namespace()
        #expect(namespace.support.path == fixture.canonicalSupport.path)
        #expect(try !namespace.hasClaim())
        #expect(!FileManager.default.fileExists(atPath: namespace.claim.path))
        #expect(!FileManager.default.fileExists(atPath: namespace.root.path))
    }

    @Test(arguments: ["Library", "Application Support"])
    func trustedAliasDoesNotAllowAnAppOwnedLink(_ component: String) throws {
        let fixture = try SupportAliasFixture()
        defer { fixture.remove() }
        let link = component == "Library"
            ? fixture.canonicalSupport.deletingLastPathComponent() : fixture.canonicalSupport
        let relocated = fixture.directory.appendingPathComponent("Relocated", isDirectory: true)
        try FileManager.default.moveItem(at: link, to: relocated)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: relocated)

        let namespace = try fixture.namespace()
        #expect(throws: PilotDiagnostic(stage: .claimCheck, reason: .path)) {
            _ = try namespace.hasClaim()
        }
    }

    @Test
    func trustedAliasMustStillResolveToTheExpectedAncestor() throws {
        let fixture = try SupportAliasFixture()
        defer { fixture.remove() }
        let other = fixture.directory.appendingPathComponent("OtherVolume", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        try FileManager.default.removeItem(at: fixture.alias)
        try FileManager.default.createSymbolicLink(at: fixture.alias, withDestinationURL: other)

        #expect(throws: RouteStoreError.unsafePath) {
            _ = try fixture.namespace()
        }
    }

    @Test
    func trustedAliasDoesNotAllowGroupWritableSupport() throws {
        let fixture = try SupportAliasFixture()
        defer { fixture.remove() }
        try #require(chmod(fixture.canonicalSupport.path, mode_t(0o770)) == 0)

        let namespace = try fixture.namespace()
        #expect(throws: PilotDiagnostic(stage: .claimCheck, reason: .path)) {
            _ = try namespace.hasClaim()
        }
    }
}

private struct SupportAliasFixture {
    let directory: URL
    let canonicalAncestor: URL
    let alias: URL
    let canonicalSupport: URL
    let aliasedSupport: URL

    init() throws {
        let path = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { Darwin.free(path) }
        directory = URL(fileURLWithPath: String(cString: path), isDirectory: true)
            .appendingPathComponent("PilotSupportAlias-\(UUID())", isDirectory: true)
        canonicalAncestor = directory.appendingPathComponent("Volume", isDirectory: true)
        alias = directory.appendingPathComponent("SystemAlias", isDirectory: true)
        let supportSuffix = ["Container", "Library", "Application Support"]
        canonicalSupport = supportSuffix.reduce(canonicalAncestor) { $0.appendingPathComponent($1, isDirectory: true) }
        aliasedSupport = supportSuffix.reduce(alias) { $0.appendingPathComponent($1, isDirectory: true) }
        try FileManager.default.createDirectory(at: canonicalSupport, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: canonicalAncestor)
    }

    func namespace() throws -> PilotNamespace {
        try PilotNamespace(systemApplicationSupport: aliasedSupport,
                           trustedAlias: alias.path, canonicalAncestor: canonicalAncestor.path)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

@MainActor
private final class Fixture {
    nonisolated static let now = Date(timeIntervalSince1970: 2_000_000_000)
    let support: URL
    let authorization: PilotAuthorizationFake
    let source = PilotLocationFake()
    let platform = PilotPlatformFake()
    let commitFault = CommitFault()
    let failClaimProtection: Bool
    var profileID = PilotNamespace.localProfileID
    var protectedDataAvailable = true
    var isBackground = false
    var namespaceCalls = 0
    var authorizationFactories = 0
    var runtimeFactories = 0

    init(authorization: LocationAuthorization = .whileInUse, failClaimProtection: Bool = false) throws {
        self.authorization = PilotAuthorizationFake(authorization)
        self.failClaimProtection = failClaimProtection
        support = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("PilotFixture-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: false)
    }

    var namespace: PilotNamespace {
        PilotNamespace(support: support, profileID: profileID, seams: RouteStoreSeams(
            protectAndVerify: { [failClaimProtection] url, item in
                if failClaimProtection, url.lastPathComponent == "RecorderPilot-v1.owner" {
                    throw RouteStoreError.protectionFailed
                }
                #if targetEnvironment(simulator)
                try RouteStoreFiles.protectAndVerify(url, as: item, readProtection: { _ in .completeUntilFirstUserAuthentication })
                #else
                try RouteStoreFiles.protectAndVerify(url, as: item)
                #endif
            },
            fault: { [commitFault] point in
                if point == .afterTransactionCommit, commitFault.armed.withLock({ $0 }) {
                    throw RouteStoreError.injectedFault(point)
                }
            },
            readProtection: { url in
                #if targetEnvironment(simulator)
                return .completeUntilFirstUserAuthentication
                #else
                return try RouteStoreFiles.readProtection(at: url)
                #endif
            }
        ))
    }

    var pilot: RecorderPilotSession {
        RecorderPilotSession(
            namespace: { self.namespaceCalls += 1; return self.namespace },
            isForeground: { true },
            isBackground: { self.isBackground },
            protectedDataAvailable: { self.protectedDataAvailable },
            makeAuthorization: { self.authorizationFactories += 1; return self.authorization },
            makeLocationSource: { self.runtimeFactories += 1; return self.source },
            makePlatform: { self.platform },
            servicesEnabled: { true },
            now: { Fixture.now }
        )
    }

    func update(secondsBeforeNow: TimeInterval = 1) -> RecorderLocationUpdate {
        RecorderLocationUpdate(
            location: CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 0,
                timestamp: Self.now.addingTimeInterval(-secondsBeforeNow)
            ),
            stationary: false
        )
    }

    func verifyStoreClosed() throws {
        let root = namespace.root
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        let storeRoot = root.appendingPathComponent("Keepsake", isDirectory: true)
            .appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(PilotNamespace.localProfileID.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent("LocalCapture-v3", isDirectory: true)
        let descriptor = try RouteStoreFiles.acquireExclusiveLock(at: storeRoot, seams: namespace.seams, create: false)
        guard Darwin.close(descriptor) == 0 else { throw RouteStoreError.lockUnavailable }
    }

    func remove() {
        guard !source.started || source.ended else {
            Issue.record("Kept fixture because the location collector was not joined.")
            return
        }
        do {
            try verifyStoreClosed()
            try FileManager.default.removeItem(at: support)
        } catch {
            Issue.record("Could not safely remove the synthetic fixture: \(error)")
        }
    }
}

private final class CommitFault: Sendable {
    let armed = Mutex(false)
}

@MainActor
private final class PilotAuthorizationFake: RecorderAuthorizationObservation {
    private var authorization: LocationAuthorization
    private(set) var requests = 0
    var onChange: (() -> Void)?
    var capabilities: LocationCapabilities {
        LocationCapabilities(servicesEnabled: true, authorization: authorization, fullAccuracy: true)
    }
    init(_ authorization: LocationAuthorization) { self.authorization = authorization }
    func refreshServicesEnabled() {}
    func requestWhenInUseAuthorization() { requests += 1 }
    func grantWhileInUse() {
        authorization = .whileInUse
        onChange?()
    }
}

@MainActor
private final class PilotLocationFake: RecorderLocationUpdateSource {
    private let startup = AsyncStream<Void>.makeStream()
    private let exitHeld = AsyncStream<Void>.makeStream()
    private var exitContinuation: CheckedContinuation<Void, Never>?
    private var receiver: (@MainActor (RecorderLocationUpdate) async -> Bool)?
    var holdExit = false
    private(set) var ended = false
    var started: Bool { receiver != nil }

    func collect(_ receive: @escaping @MainActor (RecorderLocationUpdate) async -> Bool) async throws {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        receiver = receive
        startup.continuation.finish()
        defer { ended = true }
        await withTaskCancellationHandler {
            for await _ in stream {}
        } onCancel: {
            continuation.finish()
        }
        if holdExit {
            await withCheckedContinuation { continuation in
                exitContinuation = continuation
                exitHeld.continuation.finish()
            }
        }
    }

    func waitUntilStarted() async {
        for await _ in startup.stream {}
    }

    func deliver(_ update: RecorderLocationUpdate) async -> Bool {
        guard let receiver else { return false }
        return await receiver(update)
    }

    func waitUntilExitIsHeld() async {
        for await _ in exitHeld.stream {}
    }

    func releaseExit() {
        holdExit = false
        exitContinuation?.resume()
        exitContinuation = nil
    }
}

@MainActor
private final class PilotPlatformFake: RecorderRuntimePlatform {
    let handle = PilotRuntimeHandleFake()
    private(set) var backgroundStarts = 0
    private(set) var alwaysStarts = 0
    func makeBackgroundActivityHandle() -> any RecorderBackgroundActivityHandle {
        backgroundStarts += 1
        return handle
    }
    func makeServiceSessionHandle() -> any RecorderServiceSessionHandle {
        alwaysStarts += 1
        return handle
    }
}

@MainActor
private final class PilotRuntimeHandleFake: RecorderBackgroundActivityHandle, RecorderServiceSessionHandle {
    private(set) var invalidated = false
    func invalidate() { invalidated = true }
    func collectDiagnostics(_ receive: @escaping @MainActor (RecorderServiceDiagnostic) async -> Void) async throws {}
}
