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

    /// What the debug build's phone test writes down.
    enum Note { case woke(WakeEvent.Kind), state(State), phone(lowPower: Bool, refresh: Bool) }

    private(set) var state = State.checking {
        didSet { if state != oldValue { onNote?(.state(state)) } }
    }
    @ObservationIgnored var onNote: ((Note) -> Void)?
    private(set) var problem: String?
    private(set) var permission: LocationAuthorization
    private(set) var precise: Bool
    private(set) var maintenanceFailed = false
    private(set) var isLowPower: Bool
    private var refreshAvailable = true
    private var lastKnown: RouteSample?
    let source: TrackingSource
    private let auth: PersistentAuthorization
    private let platform: any RecorderRuntimePlatform
    private let openArchive: @Sendable (Bool) async throws -> TrackingArchive?
    private let servicesEnabled: @MainActor () async -> Bool
    private let foreground: () -> Bool
    private let anchors: any WakeAnchoring
    private let phone: any TrackingSurroundings
    private let clock: TrackingClock
    private var archive: TrackingArchive?
    private var lifecycle: LocalCaptureLifecycle?
    private var busy = false
    private var stopRequested = false
    private var retryCount = 0
    private var activeSince: ContinuousClock.Instant?
    private var retry: Task<Void, Never>?
    private var maintenance: Task<Void, Never>?
    private var listeners: [UUID: AsyncStream<SavedEvent>.Continuation] = [:]
    /// Centre of the circle iOS watches for us.
    private var anchor: TrackCoordinate?
    /// The person started a recording and hasn't stopped it. Only then may iOS wake the app for us.
    @ObservationIgnored private var isWanted = false {
        didSet {
            if isWanted {
                anchors.arm(around: nil)
            } else {
                anchor = nil
                anchors.disarm()
            }
        }
    }

    init(
        observer: LocationAuthorizationObserver = LocationAuthorizationObserver(),
        upstream: any RecorderLocationUpdateSource = LiveRecorderLocationUpdateSource(),
        platform: any RecorderRuntimePlatform = CoreLocationRecorderRuntimePlatform(),
        openArchive: @escaping @Sendable (Bool) async throws -> TrackingArchive? = { try await TrackingArchive.local(create: $0) },
        anchors: any WakeAnchoring = CoreLocationWakeAnchors(),
        environment: any TrackingSurroundings = TrackingEnvironment(),
        clock: TrackingClock = TrackingClock(),
        servicesEnabled: @escaping @MainActor () async -> Bool = { await SystemLocationServicesStatusSource().servicesEnabled() },
        foreground: @escaping () -> Bool = { UIApplication.shared.applicationState == .active }
    ) {
        let auth = PersistentAuthorization(observer: observer)
        self.auth = auth
        self.platform = platform
        self.anchors = anchors
        phone = environment
        isLowPower = environment.isLowPower
        self.clock = clock
        self.openArchive = openArchive
        self.servicesEnabled = servicesEnabled
        self.foreground = foreground
        permission = observer.capabilities.authorization
        precise = observer.capabilities.fullAccuracy
        source = TrackingSource(upstream: upstream, authorization: auth, environment: environment, clock: clock)
        auth.onPermissionChange = { [weak self] in self?.permissionsChanged() }
        source.onStored = { [weak self] in
            guard let self else { return }
            retryCount = 0
            tell(.saved)
            moveAnchor()
            if source.metrics.stored.isMultiple(of: 200) { maintainHistory() }
        }
        anchors.onWake = { [weak self] event in self?.woke(event) }
        phone.onChange = { [weak self] in
            guard let self else { return }
            refreshPhone()
            onNote?(.phone(lowPower: isLowPower, refresh: refreshAvailable))
        }
        refreshPhone()
    }

    var canStop: Bool {
        switch state {
        case .starting, .recording, .interrupted, .unconfirmed: true
        default: false
        }
    }

    var canClear: Bool { state == .off && archive != nil && !busy }

    /// Call it at launch, when storage unlocks and when the app comes to the screen.
    func restore() async {
        guard !busy, !stopRequested else { return }
        refreshPhone()
        switch state {
        case .recording:
            auth.refreshServicesEnabled()
            source.environment.refreshMotion()
            source.check(woken: true)
        case .unconfirmed:
            guard await verifyLastWrite() else { return }
            await activate(explicit: false)
        default:
            await activate(explicit: false)
        }
    }

    /// A save whose outcome is unknown is looked up in the reopened store. If the store can't tell,
    /// the session is read again from disk, exactly as after a relaunch. Stop and clear stay with the person.
    private func verifyLastWrite() async -> Bool {
        guard let lifecycle else { return true }
        switch lifecycle.state {
        case .stopUnconfirmed: return false
        case .uncertain(_, let kind, _):
            guard kind == .append || kind == .begin else { return false }
            busy = true
            defer { busy = false }
            _ = try? await lifecycle.reconcileUncertain()
            guard case .uncertain = lifecycle.state, !stopRequested else { return !stopRequested }
            for _ in 0..<100 where !lifecycle.isRuntimeQuiescent { try? await clock.sleep(.milliseconds(50)) }
            guard lifecycle.isRuntimeQuiescent, !stopRequested else { return false }
            lifecycle.onChange = nil
            lifecycle.onInterruption = nil
            self.lifecycle = nil
            await archive?.close()
            archive = nil
            return true
        default: return true
        }
    }

    /// Waits until something was saved, so iOS doesn't suspend a background launch too early.
    func settle(within seconds: Int) async {
        let before = source.metrics.stored
        for _ in 0..<(seconds * 2) {
            guard isWanted, source.metrics.stored == before else { return }
            try? await clock.sleep(.milliseconds(500))
        }
    }

    private func woke(_ event: WakeEvent) {
        guard !stopRequested else { return }
        if event.kind == .leftArea, isWanted, let place = event.location ?? source.latest.map(CLLocation.init) {
            watch(TrackCoordinate(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude))
        }
        onNote?(.woke(event.kind))
        let done = phone.stayAwake("Continue recording")
        tell(.woke)
        Task {
            retryCount = 0
            await source.wake(with: event.location)
            // A running recorder only needs the check that `wake` just did. Restoring would drop its motion hint.
            if state != .recording { await restore() }
            await settle(within: 20)
            done()
        }
    }

    private func moveAnchor() {
        guard isWanted, let latest = source.latest, latest.horizontalAccuracy <= 100 else { return }
        let place = TrackCoordinate(latitude: latest.latitude, longitude: latest.longitude)
        let resting = latest.isStationary || latest.tracking?.movement == .stationary
        guard anchor.map({ $0.distance(to: place) > (resting ? 50 : 400) }) ?? true else { return }
        watch(place)
    }

    private func watch(_ place: TrackCoordinate) {
        anchor = place
        anchors.arm(around: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
    }

    private func refreshPhone() {
        isLowPower = phone.isLowPower
        refreshAvailable = phone.canRefreshInBackground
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
                locationUpdateSource: source, authorization: auth, runtimePlatform: platform, now: clock.date,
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
                isWanted = false
                return
            }
            if source.latest == nil, lastKnown == nil {
                lastKnown = try? await archive.readLastSaved(before: .distantFuture, now: clock.date())?.sample
            }
            guard !stopRequested else { return }
            let intent: TrackingIntent
            let resuming: Bool
            switch lifecycle.state {
            case .stopped:
                resuming = false
                if explicit {
                    intent = TrackingIntent(recordingID: UUID(), startedAt: clock.date())
                } else if let saved = try await unfinishedStart(archive, lifecycle) {
                    intent = saved
                } else {
                    state = .off
                    isWanted = false
                    maintainHistory()
                    return
                }
            case .resumeRequired(let epoch, _):
                guard let saved = try await archive.intent(), saved.recordingID == epoch.recordingID else {
                    state = .unconfirmed
                    isWanted = false
                    problem = "The previous session needs a verified Stop."
                    return
                }
                intent = saved
                resuming = true
                isWanted = true
            default:
                observeState()
                return
            }
            state = .starting
            let enabled = await servicesEnabled()
            guard !stopRequested else { return }
            // The observer learns this on its own a moment later, which matters when iOS launched us in the background.
            for _ in 0..<40 where enabled && !auth.capabilities.servicesEnabled {
                try? await clock.sleep(.milliseconds(50))
            }
            guard !stopRequested else { return }
            guard enabled, auth.capabilities.servicesEnabled,
                  auth.capabilities.authorization == .always, !explicit || foreground() else {
                state = resuming ? .interrupted : .permissionRequired
                problem = "Location Services and Always access are required for persistent recording."
                return
            }
            guard !stopRequested else { return }
            if explicit { try await archive.enable(intent) }
            guard !stopRequested, !explicit || foreground() else {
                if !stopRequested { state = .off }
                return
            }
            isWanted = true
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
            else {
                state = .unconfirmed
                retryLater()
            }
        }
    }

    /// Start writes the intent first and the recording second. If the app died in between, finish the job.
    /// An intent left over from a recording that did end is removed instead.
    private func unfinishedStart(
        _ archive: TrackingArchive, _ lifecycle: LocalCaptureLifecycle
    ) async throws -> TrackingIntent? {
        guard let saved = try await archive.intent() else { return nil }
        guard lifecycle.controlSnapshot?.lastControlReceipt?.epoch.recordingID != saved.recordingID else {
            try await archive.disable()
            return nil
        }
        return saved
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
            if state != .recording { activeSince = clock.instant() }
            state = .recording
        case .resumeRequired: state = .interrupted
        case .uncertain, .stopUnconfirmed:
            state = .unconfirmed
            problem = "Storage outcome unknown. Checking what was saved."
            retryLater()
        case .beginning: state = .starting
        case .stopping: state = .stopping
        case .stopped: state = .off
        case .unready: state = .checking
        }
    }

    private func interrupted(_ reason: LocalCaptureLifecycleInterruption) {
        guard !stopRequested else { return }
        if let activeSince, activeSince.duration(to: clock.instant()) >= .seconds(60) { retryCount = 0 }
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
            retryLater()
        }
    }

    private func retryLater() {
        guard isWanted, !stopRequested, retry == nil else { return }
        let delays = [1, 4, 15, 60, 300]
        let delay = delays[min(retryCount, delays.count - 1)]
        retryCount += 1
        // Without a running recording iOS suspends the app, so the first tries need borrowed time.
        let done = delay <= 15 ? phone.stayAwake("Resume recording") : nil
        retry = Task { [weak self, clock] in
            defer { done?() }
            try? await clock.sleep(.seconds(delay))
            guard !Task.isCancelled, let self else { return }
            retry = nil
            guard !busy else { return retryLater() }
            guard state == .interrupted || state == .unconfirmed else { return }
            await restore()
        }
    }

    func stop() async {
        guard canStop else { return }
        stopRequested = true
        retry?.cancel()
        retry = nil
        state = .stopping
        isWanted = false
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
        return try await TrackingReport.load(from: archive, days: days, now: clock.date())
    }

    func history(
        from: Date, to: Date, cursor: CapturePageCursor? = nil
    ) async throws -> CapturePage {
        guard let archive else { throw RouteStoreError.storeClosed }
        return try await archive.readPage(
            interval: CapturePageInterval(start: from, end: to),
            now: cursor?.queryNow ?? clock.date(), limit: 128, cursor: cursor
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
        lastKnown = nil
        tell(.cleared(at: clock.date()))
        maintainHistory()
    }

    private func tell(_ event: SavedEvent) {
        for listener in listeners.values { listener.yield(event) }
    }

    private func maintainHistory() {
        guard let archive, maintenance == nil, !phone.isLowPower else { return }
        maintenance = Task { [weak self, clock] in
            defer { self?.maintenance = nil }
            do {
                for _ in 0..<4 {
                    guard !Task.isCancelled, try await archive.prune(now: clock.date()) else { break }
                }
                self?.maintenanceFailed = false
            } catch {
                self?.maintenanceFailed = true
            }
        }
    }
}

// MARK: - Reading

extension TrackingService {
    /// The newest place this phone saved, also right after a relaunch. Always show its age.
    var position: TrackedPosition? {
        [source.latest, lastKnown].compactMap(\.self).max { $0.observedAt < $1.observedAt }.map(TrackedPosition.init)
    }

    var health: TrackingHealth {
        var issues: [TrackingHealth.Issue] = []
        let isKnown = state != .checking
        if isKnown && !auth.capabilities.servicesEnabled { issues.append(.locationServicesOff) }
        if permission != .always { issues.append(.noAlwaysAccess) }
        if state == .storageUnavailable { issues.append(.storageLocked) }
        if state == .unconfirmed { issues.append(.storageUnverified) }
        if let position, position.sample.observedAt.timeIntervalSince(clock.date()) > 60 { issues.append(.clockMovedBack) }
        if !precise { issues.append(.preciseOff) }
        if !refreshAvailable { issues.append(.backgroundRefreshOff) }
        let isBlocked = issues.contains(where: \.stopsRecording)
        let status: TrackingHealth.Status = switch state {
        case .off, .stopping: .off
        case .checking, .starting: .starting
        case .recording where isBlocked: .needsAttention
        case .recording: source.latest == nil || source.unavailable ? .waitingForLocation : .recording
        case .interrupted: isBlocked ? .needsAttention : .interrupted
        case .unconfirmed: retry == nil ? .needsAttention : .interrupted
        case .permissionRequired, .storageUnavailable: .needsAttention
        }
        return TrackingHealth(status: status, issues: issues, isLowPower: isLowPower)
    }

    /// Nothing was ever recorded on this phone, as opposed to storage that can't be read right now.
    private var hasNothing: Bool { archive == nil && (state == .off || state == .permissionRequired) }

    private func readable() throws -> TrackingArchive {
        guard let archive else { throw RouteStoreError.storeClosed }
        return archive
    }

    /// Saved rows above `sequence`, oldest first. Read until it comes back empty.
    func savedSamples(after sequence: Int64, limit: Int) async throws -> [CaptureSampleEnvelope] {
        if hasNothing { return [] }
        return try await readable().readSaved(after: sequence, limit: limit, now: clock.date()).items
    }

    func lastSavedSequence() async throws -> Int64 { try await savedState().lastSequence }

    func savedState() async throws -> SavedState {
        if hasNothing { return SavedState(lastSequence: 0, clearedThroughSequence: 0) }
        let page = try await readable().readSaved(after: .max, limit: 1, now: clock.date())
        return SavedState(lastSequence: page.lastSequence, clearedThroughSequence: page.clearedThroughSequence)
    }

    func savedEvents() -> AsyncStream<SavedEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<SavedEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor [weak self] in self?.listeners[id] = nil }
        }
        return stream
    }

    /// Asks for one new fix and saves it even if the phone hasn't moved. `nil` when not recording or too slow.
    func freshFix(timeout: Duration = .seconds(20)) async -> RouteSample? {
        guard state == .recording else { return nil }
        let before = source.latest?.id
        let asked = clock.date()
        let deadline = clock.instant() + timeout
        source.askForFix()
        while state == .recording, !Task.isCancelled {
            if let latest = source.latest, latest.id != before, asked.timeIntervalSince(latest.observedAt) < 10 {
                return latest
            }
            guard clock.instant() < deadline else { break }
            try? await clock.sleep(.milliseconds(200))
        }
        return nil
    }

    /// Stops, trips and missing time for one calendar day.
    func day(containing date: Date, calendar: Calendar = .current) async throws -> DayTimeline {
        guard let interval = calendar.dateInterval(of: .day, for: date) else {
            throw CapturePersistenceError.invalidHistoryRequest
        }
        var samples: [CaptureSampleEnvelope] = []
        if !hasNothing {
            let archive = try readable()
            for attempt in 1... {
                do {
                    samples = try await Self.samples(in: interval, from: archive, now: clock.date())
                    break
                } catch CapturePersistenceError.cursorInvalidated where attempt < 3 {
                    // Old rows were cleaned up while we were reading.
                }
            }
        }
        return await Self.timeline(samples, interval, isOpen: isWanted && interval.contains(clock.date()))
    }

    private static func samples(
        in interval: DateInterval, from archive: TrackingArchive, now: Date
    ) async throws -> [CaptureSampleEnvelope] {
        var samples: [CaptureSampleEnvelope] = []
        // The neighbours on both sides show a night at home as one stop.
        if let before = try await archive.readLastSaved(before: interval.start, now: now) { samples.append(before) }
        let day = CapturePageInterval(start: interval.start, end: interval.end)
        var cursor: CapturePageCursor?
        repeat {
            try Task.checkCancellation()
            let page = try await archive.readPage(interval: day, now: now, limit: 256, cursor: cursor)
            samples += page.items
            cursor = page.nextCursor
        } while cursor != nil
        let later = CapturePageInterval(start: interval.end, end: .distantFuture)
        samples += try await archive.readPage(interval: later, now: now, limit: 1, cursor: nil).items
        return samples
    }

    @concurrent
    private nonisolated static func timeline(
        _ samples: [CaptureSampleEnvelope], _ interval: DateInterval, isOpen: Bool
    ) async -> DayTimeline {
        DayTimeline(samples: samples, in: interval, isOpen: isOpen)
    }

    /// Starts of the days that have saved points, newest first.
    func days(last count: Int, calendar: Calendar = .current) async throws -> [Date] {
        if hasNothing { return [] }
        let archive = try readable()
        let now = clock.date()
        var days: [Date] = []
        for offset in 0..<max(0, min(count, 91)) {
            try Task.checkCancellation()
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now),
                  let day = calendar.dateInterval(of: .day, for: date) else { continue }
            let page = try await archive.readPage(
                interval: CapturePageInterval(start: day.start, end: day.end), now: now, limit: 1, cursor: nil
            )
            if !page.items.isEmpty { days.append(day.start) }
        }
        return days
    }
}

private extension CLLocation {
    convenience init(_ sample: RouteSample) {
        self.init(latitude: sample.latitude, longitude: sample.longitude)
    }
}
