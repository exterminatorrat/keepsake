import CoreLocation
import CoreMotion
import Foundation
import Observation
import UIKit

@MainActor
final class TrackingEnvironment {
    private let motion = CMMotionActivityManager()
    private var hint: MotionHint?
    private var generation = UUID()
    private var ownsBatteryMonitor = false
    private var active = false

    func begin() {
        active = true
        ownsBatteryMonitor = !UIDevice.current.isBatteryMonitoringEnabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        if CMMotionActivityManager.authorizationStatus() == .authorized { enableMotion() }
    }

    func enableMotion() {
        guard active, CMMotionActivityManager.isActivityAvailable() else { return }
        let token = UUID()
        generation = token
        motion.startActivityUpdates(to: .main) { [weak self] activity in
            guard let activity else { return }
            let movement: Movement
            if activity.automotive { movement = .automotive }
            else if activity.cycling { movement = .cycling }
            else if activity.running { movement = .running }
            else if activity.walking { movement = .walking }
            else if activity.stationary { movement = .stationary }
            else { movement = .unknown }
            let hint = MotionHint(
                movement: movement,
                confidence: activity.confidence == .high ? .high : activity.confidence == .medium ? .medium : .low,
                since: activity.startDate
            )
            Task { @MainActor [weak self] in
                guard let self, generation == token else { return }
                self.hint = hint
            }
        }
    }

    func end() {
        active = false
        generation = UUID()
        motion.stopActivityUpdates()
        hint = nil
        if ownsBatteryMonitor { UIDevice.current.isBatteryMonitoringEnabled = false }
        ownsBatteryMonitor = false
    }

    func refreshMotion() {
        guard active else { return }
        hint = nil
        if CMMotionActivityManager.authorizationStatus() == .authorized {
            enableMotion()
        } else {
            generation = UUID()
            motion.stopActivityUpdates()
        }
    }

    func conditions(precise: Bool) -> TrackingConditions {
        let device = UIDevice.current
        let battery = device.batteryLevel
        let process = ProcessInfo.processInfo
        let thermal = process.thermalState
        return TrackingConditions(
            precise: precise, background: UIApplication.shared.applicationState == .background,
            lowPower: process.isLowPowerModeEnabled,
            lowBattery: battery >= 0 && battery <= 0.2 && device.batteryState == .unplugged,
            thermalPressure: thermal == .serious || thermal == .critical,
            motion: CMMotionActivityManager.authorizationStatus() == .authorized ? hint : nil
        )
    }
}

struct TrackingMetrics {
    var received = 0
    var rejected = 0
    var redundant = 0
    var stored = 0
    var backgroundConfirmed = 0
    var lastBackgroundConfirmation: Date?
    var lastSave: Date?
    var lastUsableObservation: Date?
    var firstUsableDelay: TimeInterval?
    var worstMovingGap: TimeInterval = 0
    var worstCommitDelay: Duration = .zero
    var recoveries = 0
    private var movingGaps = [Int](repeating: 0, count: 602)
    private var movingIntervals = 0

    mutating func recordMovingGap(_ seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0 else { return }
        worstMovingGap = max(worstMovingGap, seconds)
        movingGaps[Int(min(601, seconds.rounded(.up)))] += 1
        movingIntervals += 1
    }

    var p95MovingGap: Int? {
        guard movingIntervals > 0 else { return nil }
        var remaining = Int(ceil(0.95 * Double(movingIntervals)))
        for (seconds, count) in movingGaps.enumerated() {
            remaining -= count
            if remaining <= 0 { return seconds }
        }
        return nil
    }
}

@Observable @MainActor
final class TrackingSource: RecorderLocationUpdateSource {
    private let upstream: any RecorderLocationUpdateSource
    private let authorization: any RecorderAuthorizationObservation
    let environment: TrackingEnvironment
    private var policy: TrackingPolicy?
    private var startedAt = Date.distantPast
    private var delivery = ContinuousClock.now
    private(set) var metrics = TrackingMetrics()
    private(set) var latest: RouteSample?
    private(set) var unavailable = false
    var onStored: (() -> Void)?

    init(
        upstream: any RecorderLocationUpdateSource, authorization: any RecorderAuthorizationObservation,
        environment: TrackingEnvironment
    ) {
        self.upstream = upstream
        self.authorization = authorization
        self.environment = environment
    }

    func configure(_ intent: TrackingIntent, resuming: Bool) {
        startedAt = intent.startedAt
        if !resuming { reset() }
        policy = TrackingPolicy(startedAt: startedAt, resuming: resuming)
        if resuming { metrics.recoveries += 1 }
        unavailable = false
    }

    func reset() {
        policy = nil
        metrics = TrackingMetrics()
        latest = nil
        unavailable = false
    }

    func collect(_ receive: @escaping @MainActor (RecorderLocationUpdate) async -> Bool) async throws {
        environment.begin()
        defer { environment.end() }
        try await upstream.collect { [weak self] update in
            guard let self, !Task.isCancelled else { return false }
            if authorization.capabilities.authorization != .always {
                return await receive(RecorderLocationUpdate(location: nil, stationary: false, authorizationDenied: true))
            }
            if update.sessionBlocked && !update.authorizationDenied && !update.authorizationDeniedGlobally {
                unavailable = true
                policy?.unavailable()
                return true
            }
            return await receive(update)
        }
    }

    func prepare(_ update: RecorderLocationUpdate, epoch: CaptureEpoch, now: Date) -> RouteSample? {
        guard let location = update.location, !update.locationUnavailable else {
            unavailable = true
            policy?.unavailable()
            return nil
        }
        metrics.received += 1
        delivery = .now
        let conditions = environment.conditions(precise: authorization.capabilities.fullAccuracy && !update.accuracyLimited)
        let sample = RouteSample(location: location, recordingID: epoch.recordingID, isStationary: update.stationary)
        switch policy?.evaluate(sample, receivedAt: now, conditions: conditions) {
        case .save(let chosen): return chosen
        case .redundant: metrics.redundant += 1
        case .rejected, nil: metrics.rejected += 1
        }
        return nil
    }

    func completed(_ sample: RouteSample, disposition: SampleIngestResult, at now: Date) {
        guard disposition == .stored, let evidence = sample.tracking else {
            metrics.rejected += 1
            return
        }
        policy?.confirm(sample)
        metrics.stored += 1
        metrics.lastSave = now
        metrics.worstCommitDelay = max(metrics.worstCommitDelay, delivery.duration(to: .now))
        if evidence.background && UIApplication.shared.applicationState == .background {
            metrics.backgroundConfirmed += 1
            metrics.lastBackgroundConfirmation = now
        }
        if evidence.quality == .precise, now.timeIntervalSince(sample.observedAt) <= 60 {
            if let last = metrics.lastUsableObservation, evidence.movement != .stationary,
               latest?.tracking?.movement != .stationary {
                metrics.recordMovingGap(sample.observedAt.timeIntervalSince(last))
            }
            if metrics.firstUsableDelay == nil, metrics.recoveries == 0 {
                metrics.firstUsableDelay = now.timeIntervalSince(startedAt)
            }
            metrics.lastUsableObservation = sample.observedAt
            unavailable = false
        }
        if evidence.quality != .delayed { latest = sample }
        onStored?()
    }
}
