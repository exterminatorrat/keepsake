import Foundation

public enum CMAuthorizationStatus: Sendable { case authorized, denied }
public enum CMMotionActivityConfidence: Sendable { case low, medium, high }

public final class CMMotionActivity: Sendable {
    public let automotive = false, cycling = false, running = false, walking = false, stationary = false
    public let confidence = CMMotionActivityConfidence.low
    public let startDate = Date.distantPast
}

public final class CMMotionActivityManager: Sendable {
    public init() {}
    public static func authorizationStatus() -> CMAuthorizationStatus { .denied }
    public static func isActivityAvailable() -> Bool { false }
    public func startActivityUpdates(to queue: OperationQueue, withHandler handler: @escaping @Sendable (CMMotionActivity?) -> Void) {}
    public func stopActivityUpdates() {}
}
