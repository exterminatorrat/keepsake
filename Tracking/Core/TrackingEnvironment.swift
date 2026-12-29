import CoreMotion
import Foundation
import UIKit

/// What the phone says about itself. Tests replace it with a made-up phone.
@MainActor
protocol TrackingSurroundings: AnyObject {
    var isBackground: Bool { get }
    var isLowPower: Bool { get }
    /// Off in Settings, and iOS may also hold it back in Low Power Mode.
    var canRefreshInBackground: Bool { get }
    /// Low Power Mode or background refresh was switched.
    var onChange: (() -> Void)? { get set }
    /// Asks iOS not to suspend the app until the returned closure is called.
    func stayAwake(_ reason: String) -> @MainActor () -> Void
    func begin()
    func end()
    func enableMotion()
    func refreshMotion()
    func conditions(precise: Bool) -> TrackingConditions
}

@MainActor
final class TrackingEnvironment: TrackingSurroundings {
    private let motion = CMMotionActivityManager()
    private var hint: MotionHint?
    private var generation = UUID()
    private var ownsBatteryMonitor = false
    private var active = false

    var onChange: (() -> Void)?

    init() {
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange,
                     UIApplication.backgroundRefreshStatusDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?() }
            }
        }
    }

    var isBackground: Bool { UIApplication.shared.applicationState == .background }
    var isLowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    var canRefreshInBackground: Bool { UIApplication.shared.backgroundRefreshStatus == .available }

    func stayAwake(_ reason: String) -> @MainActor () -> Void {
        let time = BackgroundTime(reason)
        return { time.end() }
    }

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
            precise: precise, background: isBackground,
            lowPower: isLowPower,
            lowBattery: battery >= 0 && battery <= 0.2 && device.batteryState == .unplugged,
            thermalPressure: thermal == .serious || thermal == .critical,
            motion: CMMotionActivityManager.authorizationStatus() == .authorized ? hint : nil
        )
    }
}

/// Keeps the app awake for a moment after iOS launched or woke it.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
