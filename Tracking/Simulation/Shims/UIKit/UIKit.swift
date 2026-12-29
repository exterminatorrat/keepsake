import Foundation

public struct UIBackgroundTaskIdentifier: Equatable, Sendable {
    public static let invalid = UIBackgroundTaskIdentifier()
}

@MainActor
public final class UIApplication {
    public enum State: Sendable { case active, inactive, background }
    public enum RefreshStatus: Sendable { case available, denied, restricted }
    public static let shared = UIApplication()
    public nonisolated static let backgroundRefreshStatusDidChangeNotification = Notification.Name("refresh")
    public let applicationState = State.background
    public let backgroundRefreshStatus = RefreshStatus.available
    public func beginBackgroundTask(withName: String, expirationHandler: @escaping @Sendable () -> Void) -> UIBackgroundTaskIdentifier { .invalid }
    public func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) {}
}

@MainActor
public final class UIDevice {
    public enum BatteryState: Sendable { case unknown, unplugged, charging, full }
    public static let current = UIDevice()
    public var isBatteryMonitoringEnabled = false
    public let batteryLevel: Float = -1
    public let batteryState = BatteryState.unknown
}

extension Notification.Name {
    public static let NSProcessInfoPowerStateDidChange = Notification.Name("power")
}

extension ProcessInfo {
    public enum ThermalState: Sendable { case nominal, fair, serious, critical }
    public var isLowPowerModeEnabled: Bool { false }
    public var thermalState: ThermalState { .nominal }
}
