import Foundation
import Observation

enum PilotPhase: Equatable {
    case idle, preparing, unlockRequired, permissionRequested, permissionUnavailable
    case servicesUnavailable, foregroundRequired, waiting, received, stopping, stopped
    case interrupted, uncertain, profileUnavailable

    var canPrepare: Bool {
        switch self {
        case .idle, .unlockRequired, .permissionRequested, .permissionUnavailable,
             .servicesUnavailable, .foregroundRequired:
            true
        default:
            false
        }
    }

    var canStop: Bool {
        self == .waiting || self == .received || self == .interrupted
    }
}

@MainActor
@Observable
final class RecorderPilotSession {
    private(set) var phase = PilotPhase.idle
    private(set) var profileDiagnostic: PilotDiagnostic?
    private(set) var receivedCount = 0
    private(set) var savedCount = 0
    private(set) var lastSavedFixAt: Date?
    private(set) var lastConfirmedSaveAt: Date?
    private(set) var backgroundSavedCount = 0
    private(set) var lastBackgroundSaveAt: Date?

    private let namespace: () throws -> PilotNamespace
    private let isForeground: () -> Bool
    private let isBackground: () -> Bool
    private let protectedDataAvailable: () -> Bool
    private let makeAuthorization: () -> any RecorderAuthorizationObservation
    private let makeLocationSource: () -> any RecorderLocationUpdateSource
    private let makePlatform: () -> any RecorderRuntimePlatform
    private let servicesEnabled: @MainActor () async -> Bool
    private let now: @Sendable () -> Date
    @ObservationIgnored private var authorization: (any RecorderAuthorizationObservation)?
    @ObservationIgnored private var bound: BoundPilotStore?
    @ObservationIgnored private var lifecycle: LocalCaptureLifecycle?
    @ObservationIgnored private var failureTeardown: Task<Bool, Never>?

    init(
        namespace: @escaping () throws -> PilotNamespace,
        isForeground: @escaping () -> Bool,
        isBackground: @escaping () -> Bool,
        protectedDataAvailable: @escaping () -> Bool,
        makeAuthorization: @escaping () -> any RecorderAuthorizationObservation,
        makeLocationSource: @escaping () -> any RecorderLocationUpdateSource,
        makePlatform: @escaping () -> any RecorderRuntimePlatform,
        servicesEnabled: @escaping @MainActor () async -> Bool,
        now: @escaping @Sendable () -> Date
    ) {
        self.namespace = namespace
        self.isForeground = isForeground
        self.isBackground = isBackground
        self.protectedDataAvailable = protectedDataAvailable
        self.makeAuthorization = makeAuthorization
        self.makeLocationSource = makeLocationSource
        self.makePlatform = makePlatform
        self.servicesEnabled = servicesEnabled
        self.now = now
    }

    func start() async {
        guard canOpenFromForeground() else { return }
        phase = .preparing
        do {
            let namespace = try namespace()
            if try namespace.hasClaim() {
                try await inspectPrevious(in: namespace)
                return
            }

            let authorization = authorization ?? makeAuthorization()
            self.authorization = authorization
            guard await servicesEnabled() else {
                phase = .servicesUnavailable
                return
            }
            guard isForeground() else {
                phase = .foregroundRequired
                return
            }
            guard protectedDataAvailable() else {
                phase = .unlockRequired
                return
            }
            switch authorization.capabilities.authorization {
            case .notDetermined:
                phase = .permissionRequested
                authorization.requestWhenInUseAuthorization()
                return
            case .whileInUse:
                guard authorization.capabilities.servicesEnabled else {
                    phase = .servicesUnavailable
                    return
                }
            case .always, .denied, .restricted:
                phase = .permissionUnavailable
                return
            }

            let bound = try await namespace.reserve()
            let lifecycle = try await bind(bound, authorization: authorization)
            guard isForeground(), protectedDataAvailable(), phase == .preparing,
                  authorization.capabilities.authorization == .whileInUse else {
                if phase != .profileUnavailable { blockAsUncertain() }
                return
            }
            _ = try await lifecycle.startNewRecording(recordingID: UUID())
        } catch {
            if phase != .profileUnavailable {
                if bound == nil {
                    loseProfile(PilotDiagnostic(stage: .support, error: error))
                } else {
                    blockAsUncertain()
                }
            }
        }
    }

    func checkPrevious() async {
        guard canOpenFromForeground() else { return }
        phase = .preparing
        do {
            let namespace = try namespace()
            if try namespace.hasClaim() {
                try await inspectPrevious(in: namespace)
            } else {
                phase = .idle
            }
        } catch {
            loseProfile(PilotDiagnostic(stage: .support, error: error))
        }
    }

    func stop() async {
        guard phase.canStop, let lifecycle, let bound else { return }
        phase = .stopping
        do {
            _ = try await lifecycle.stop()
            guard phase != .profileUnavailable else { return }
            guard lifecycle.isRuntimeQuiescent, let control = lifecycle.controlSnapshot,
                  control.activeEpoch == nil, control.lastControlReceipt?.kind == .stop,
                  case .stopped = lifecycle.state else {
                blockAsUncertain()
                return
            }
            try bound.verify()
            let current = try await bound.store.persistence.readControl()
            guard phase == .stopping, current == control else {
                if phase == .stopping { blockAsUncertain() }
                return
            }
            try bound.verify()
            await bound.store.close()
            if phase == .stopping { phase = .stopped }
        } catch {
            if phase != .profileUnavailable { blockAsUncertain() }
        }
    }

    func foregroundBecameActive() async {
        verifyVisibleProfile()
        guard phase.canStop, let bound else { return }
        do {
            _ = try await bound.store.persistence.readControl()
            verifyVisibleProfile()
        } catch {
            if phase.canStop { loseProfile(PilotDiagnostic(stage: .controlRead, error: error)) }
        }
    }

    func waitForFailureTeardown() async -> Bool {
        guard let failureTeardown else { return false }
        return await failureTeardown.value
    }

    private func verifyVisibleProfile() {
        guard let bound, phase != .profileUnavailable else { return }
        do {
            try bound.verify()
        } catch {
            loseProfile(PilotDiagnostic(stage: .boundRecheck, error: error))
        }
    }

    private func canOpenFromForeground() -> Bool {
        guard phase.canPrepare else { return false }
        guard isForeground() else {
            phase = .foregroundRequired
            return false
        }
        guard protectedDataAvailable() else {
            phase = .unlockRequired
            return false
        }
        return true
    }

    private func inspectPrevious(in namespace: PilotNamespace) async throws {
        let bound = try await namespace.openClaimed()
        let lifecycle = try await bind(bound, authorization: nil)
        guard phase != .profileUnavailable else { return }
        switch lifecycle.state {
        case .resumeRequired:
            phase = .interrupted
        case .stopped where lifecycle.controlSnapshot?.lastControlReceipt?.kind == .stop:
            try bound.verify()
            await bound.store.close()
            if phase == .preparing { phase = .stopped }
        default:
            blockAsUncertain()
        }
    }

    private func bind(
        _ bound: BoundPilotStore, authorization: (any RecorderAuthorizationObservation)?
    ) async throws -> LocalCaptureLifecycle {
        self.bound = bound
        let permission = PilotRuntimeAuthorization(authorization)
        let lifecycle: LocalCaptureLifecycle
        do {
            lifecycle = try await LocalCaptureLifecycle.open(
                persistence: PilotPersistence(bound: bound, now: now, report: { [weak self] in self?.receive($0) }),
                reopenVerifiedStore: { throw PilotProfileError.recoveryDisabled },
                locationUpdateSource: makeLocationSource(),
                authorization: permission,
                runtimePlatform: makePlatform(),
                now: now,
                isLocationServicesEnabled: { [weak self] in
                    guard let self, await self.servicesEnabled(), self.isForeground(),
                          permission.capabilities.authorization == .whileInUse else { return false }
                    self.verifyVisibleProfile()
                    return self.phase != .profileUnavailable
                }
            )
        } catch {
            await bound.store.close()
            throw error
        }
        self.lifecycle = lifecycle
        lifecycle.onChange = { [weak self] in self?.lifecycleChanged() }
        if phase == .profileUnavailable || phase == .uncertain {
            beginFailureTeardown()
        }
        return lifecycle
    }

    private func lifecycleChanged() {
        guard phase != .profileUnavailable, phase != .uncertain, let lifecycle else { return }
        switch lifecycle.state {
        case .active where phase == .preparing:
            phase = .waiting
        case .resumeRequired where phase != .stopping:
            phase = .interrupted
        case .stopUnconfirmed, .uncertain:
            blockAsUncertain()
        default:
            break
        }
    }

    private func receive(_ event: PilotCaptureEvent) {
        if case .profileUnavailable(let diagnostic) = event {
            loseProfile(diagnostic)
            return
        }
        guard phase == .waiting || phase == .received || phase == .stopping else { return }
        switch event {
        case .received:
            receivedCount += 1
            if phase == .waiting { phase = .received }
        case .saved(let count, let observedAt, let confirmedAt):
            savedCount += count
            lastSavedFixAt = observedAt
            lastConfirmedSaveAt = confirmedAt
            if isBackground() {
                backgroundSavedCount += count
                lastBackgroundSaveAt = confirmedAt
            }
        case .profileUnavailable:
            break
        }
    }

    private func loseProfile(_ diagnostic: PilotDiagnostic) {
        guard phase != .profileUnavailable else { return }
        hideEvidence()
        profileDiagnostic = profileDiagnostic ?? diagnostic
        phase = .profileUnavailable
        beginFailureTeardown()
    }

    private func blockAsUncertain() {
        hideEvidence()
        phase = .uncertain
        beginFailureTeardown()
    }

    private func beginFailureTeardown() {
        guard failureTeardown == nil, let lifecycle, let bound else { return }
        failureTeardown = Task {
            _ = try? await lifecycle.dispose()
            guard lifecycle.isRuntimeQuiescent else { return false }
            await bound.store.close()
            return true
        }
    }

    private func hideEvidence() {
        receivedCount = 0
        savedCount = 0
        lastSavedFixAt = nil
        lastConfirmedSaveAt = nil
        backgroundSavedCount = 0
        lastBackgroundSaveAt = nil
    }
}

@MainActor
private final class PilotRuntimeAuthorization: RecorderAuthorizationObservation {
    private let observation: (any RecorderAuthorizationObservation)?

    init(_ observation: (any RecorderAuthorizationObservation)?) {
        self.observation = observation
    }

    var capabilities: LocationCapabilities {
        guard let capabilities = observation?.capabilities,
              capabilities.authorization == .whileInUse else {
            return LocationCapabilities(servicesEnabled: false, authorization: .restricted, fullAccuracy: false)
        }
        return capabilities
    }

    var onChange: (() -> Void)? {
        get { observation?.onChange }
        set { observation?.onChange = newValue }
    }

    func refreshServicesEnabled() { observation?.refreshServicesEnabled() }
    func requestWhenInUseAuthorization() {}
}
