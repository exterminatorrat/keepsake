import CoreLocation
import Foundation
import Observation
import UIKit

@MainActor
final class PersistentAuthorization: RecorderAuthorizationObservation {
    let observer: LocationAuthorizationObserver
    var onChange: (() -> Void)?
    var onPermissionChange: (() -> Void)?

    init(observer: LocationAuthorizationObserver) {
        self.observer = observer
        observer.onChange = { [weak self] in
            self?.onChange?()
            self?.onPermissionChange?()
        }
    }

    var capabilities: LocationCapabilities {
        let actual = observer.capabilities
        return LocationCapabilities(
            servicesEnabled: actual.servicesEnabled,
            authorization: actual.authorization == .always ? .always : .denied,
            fullAccuracy: actual.fullAccuracy
        )
    }

    func refreshServicesEnabled() { observer.refreshServicesEnabled() }
    func requestWhenInUseAuthorization() {}
}

@Observable @MainActor
final class TrackingService {
    enum State: Equatable {
        case checking, off, permissionRequired, starting, recording, interrupted, stopping, unconfirmed, storageUnavailable
    }

    private(set) var state = State.checking
    private(set) var problem: String?
    private(set) var permission: LocationAuthorization
    private(set) var precise: Bool
    private(set) var maintenanceFailed = false
    let source: TrackingSource
    private let auth: PersistentAuthorization
    private let platform: any RecorderRuntimePlatform
    private let openArchive: @Sendable (Bool) async throws -> TrackingArchive?
    private let servicesEnabled: @MainActor () async -> Bool
    private let foreground: () -> Bool
    private var archive: TrackingArchive?
    private var lifecycle: LocalCaptureLifecycle?
    private var busy = false
    private var stopRequested = false
    private var retryCount = 0
    private var activeSince: ContinuousClock.Instant?
    private var retry: Task<Void, Never>?
    private var maintenance: Task<Void, Never>?

    init(
        observer: LocationAuthorizationObserver = LocationAuthorizationObserver(),
        upstream: any RecorderLocationUpdateSource = LiveRecorderLocationUpdateSource(),
        platform: any RecorderRuntimePlatform = CoreLocationRecorderRuntimePlatform(),
        openArchive: @escaping @Sendable (Bool) async throws -> TrackingArchive? = { try await TrackingArchive.local(create: $0) },
        servicesEnabled: @escaping @MainActor () async -> Bool = { await SystemLocationServicesStatusSource().servicesEnabled() },
        foreground: @escaping () -> Bool = { UIApplication.shared.applicationState == .active }
    ) {
        let auth = PersistentAuthorization(observer: observer)
        self.auth = auth
        self.platform = platform
        self.openArchive = openArchive
        self.servicesEnabled = servicesEnabled
        self.foreground = foreground
        permission = observer.capabilities.authorization
        precise = observer.capabilities.fullAccuracy
        source = TrackingSource(upstream: upstream, authorization: auth, environment: TrackingEnvironment())
        auth.onPermissionChange = { [weak self] in self?.permissionsChanged() }
        source.onStored = { [weak self] in
            guard let self else { return }
            retryCount = 0
            if source.metrics.stored.isMultiple(of: 200) { maintainHistory() }
        }
    }

    var canStop: Bool {
        switch state {
        case .starting, .recording, .interrupted, .unconfirmed: true
        default: false
        }
    }

    var canClear: Bool { state == .off && archive != nil && !busy }

    func restore() async {
        guard !busy, state != .unconfirmed, !stopRequested else { return }
        if state == .recording {
            auth.refreshServicesEnabled()
            source.environment.refreshMotion()
            return
        }
        await activate(explicit: false)
    }

    func start() async {
        guard foreground(), !busy, state == .off || state == .permissionRequired else { return }
        switch auth.observer.capabilities.authorization {
        case .notDetermined:
            state = .permissionRequired
            auth.observer.requestWhenInUseAuthorization()
        case .whileInUse:
            state = .permissionRequired
            auth.observer.requestAlwaysAuthorization()
        case .always:
            stopRequested = false
            retryCount = 0
            await activate(explicit: true)
        case .restricted, .denied:
            state = .permissionRequired
        }
    }

    private func bind(create: Bool) async throws -> Bool {
        if lifecycle != nil { return true }
        guard let store = try await openArchive(create) else { return false }
        do {
            let session = try await LocalCaptureLifecycle.open(
                persistence: store, reopenVerifiedStore: { try await store.reopen() },
                locationUpdateSource: source, authorization: auth, runtimePlatform: platform,
                isLocationServicesEnabled: servicesEnabled
            )
            session.onChange = { [weak self] in self?.observeState() }
            session.onInterruption = { [weak self] reason in self?.interrupted(reason) }
            archive = store
            lifecycle = session
            return true
        } catch {
            await store.close()
            throw error
        }
    }

    private func activate(explicit: Bool) async {
        busy = true
        defer { busy = false }
        retry?.cancel()
        retry = nil
        problem = nil
        state = .checking
        do {
            guard try await bind(create: explicit), let archive, let lifecycle else {
                state = .off
                return
            }
            guard !stopRequested else { return }
            let intent: TrackingIntent
            let resuming: Bool
            switch lifecycle.state {
            case .stopped:
                guard explicit else {
                    state = .off
                    maintainHistory()
                    return
                }
                resuming = false
                intent = TrackingIntent(recordingID: UUID(), startedAt: .now)
            case .resumeRequired(let epoch, _):
                guard let saved = try await archive.intent(), saved.recordingID == epoch.recordingID else {
                    state = .unconfirmed
                    problem = "The previous session needs a verified Stop."
                    return
                }
                intent = saved
                resuming = true
            default:
                observeState()
                return
            }
            state = .starting
            let enabled = await servicesEnabled()
            guard !stopRequested else { return }
            guard enabled, auth.capabilities.servicesEnabled,
                  auth.capabilities.authorization == .always, !explicit || foreground() else {
                state = resuming ? .interrupted : .permissionRequired
                problem = "Location Services and Always access are required for persistent recording."
                return
            }
            guard !stopRequested else { return }
            if !resuming { try await archive.enable(intent) }
            guard !stopRequested, !explicit || foreground() else {
                if !stopRequested { state = .off }
                return
            }
            source.configure(intent, resuming: resuming)
            if resuming {
                _ = try await lifecycle.resume()
            } else {
                _ = try await lifecycle.startNewRecording(recordingID: intent.recordingID)
            }
            observeState()
        } catch {
            guard !stopRequested else { return }
            problem = "Could not verify the local recording. Check storage and unlock the phone."
            if lifecycle == nil { state = .storageUnavailable }
            else { state = .unconfirmed }
        }
    }

    private func permissionsChanged() {
        let actual = auth.observer.capabilities
        permission = actual.authorization
        precise = actual.fullAccuracy
        if actual.servicesEnabled && permission == .always && state == .interrupted && !stopRequested {
            Task { await restore() }
        }
    }

    private func observeState() {
        guard let lifecycle, !stopRequested else { return }
        switch lifecycle.state {
        case .active:
            if state != .recording { activeSince = .now }
            state = .recording
        case .resumeRequired: state = .interrupted
        case .uncertain, .stopUnconfirmed:
            state = .unconfirmed
            problem = "Storage outcome unknown. Verify Stop before continuing."
        case .beginning: state = .starting
        case .stopping: state = .stopping
        case .stopped: state = .off
        case .unready: state = .checking
        }
    }

    private func interrupted(_ reason: LocalCaptureLifecycleInterruption) {
        guard !stopRequested else { return }
        if let activeSince, activeSince.duration(to: .now) >= .seconds(60) { retryCount = 0 }
        activeSince = nil
        state = .interrupted
        switch reason {
        case .authorizationLost, .alwaysAuthorizationDenied, .locationServicesDisabled:
            problem = "Location access interrupted. Check Settings."
        case .persistenceFailed, .locationStreamEnded, .locationStreamFailed, .serviceSessionEnded, .serviceSessionFailed:
            guard case .resumeRequired = lifecycle?.state else {
                observeState()
                return
            }
            if case .persistenceFailed = reason {
                problem = "Local save failed. Checking whether the session can resume."
            } else {
                problem = "Location stream interrupted."
            }
            let delays = [1, 4, 15, 60, 300]
            guard retryCount < delays.count else { return }
            let delay = delays[retryCount]
            retryCount += 1
            retry?.cancel()
            retry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.state == .interrupted else { return }
                self.retry = nil
                await self.restore()
            }
        }
    }

    func stop() async {
        guard canStop else { return }
        stopRequested = true
        retry?.cancel()
        retry = nil
        state = .stopping
        guard let lifecycle, let archive else {
            state = .unconfirmed
            return
        }
        async let disarm: Void = archive.disable()
        do {
            if case .uncertain = lifecycle.state {
                _ = try await lifecycle.reconcileUncertain()
            }
            if case .stopUnconfirmed = lifecycle.state {
                _ = try await lifecycle.retryStop()
            } else {
                _ = try await lifecycle.stop()
            }
            try await disarm
            let snapshot = try await archive.readControl()
            guard snapshot.activeEpoch == nil, let control = lifecycle.controlSnapshot,
                  snapshot.hasSameRecordingIntent(as: control),
                  lifecycle.isRuntimeQuiescent, case .stopped = lifecycle.state else {
                throw CapturePersistenceError.invalidControlState
            }
            problem = nil
            state = .off
            maintainHistory()
        } catch {
            state = .unconfirmed
            problem = "Stop is unconfirmed. Retry to verify the protected store."
        }
    }

    func report(days: Int) async throws -> TrackingReport {
        guard let archive else {
            guard state == .off || state == .permissionRequired else { throw RouteStoreError.storeClosed }
            return TrackingReport(days: days)
        }
        return try await TrackingReport.load(from: archive, days: days, now: .now)
    }

    func history(
        from: Date, to: Date, cursor: CapturePageCursor? = nil
    ) async throws -> CapturePage {
        guard let archive else { throw RouteStoreError.storeClosed }
        return try await archive.readPage(
            interval: CapturePageInterval(start: from, end: to),
            now: cursor?.queryNow ?? .now, limit: 128, cursor: cursor
        )
    }

    func clearHistory() async throws {
        guard !busy, state == .off, let lifecycle, let snapshot = lifecycle.controlSnapshot else {
            throw CapturePersistenceError.recordingActive
        }
        busy = true
        defer { busy = false }
        stopRequested = false
        maintenance?.cancel()
        await maintenance?.value
        _ = try await lifecycle.clearHistory(expectedControlRevision: snapshot.revision, operationID: UUID())
        source.reset()
        maintainHistory()
    }

    private func maintainHistory() {
        guard let archive, maintenance == nil, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        maintenance = Task { [weak self] in
            defer { self?.maintenance = nil }
            do {
                for _ in 0..<4 {
                    guard !Task.isCancelled, try await archive.prune(now: .now) else { break }
                    await Task.yield()
                }
                self?.maintenanceFailed = false
            } catch {
                self?.maintenanceFailed = true
            }
        }
    }
}
