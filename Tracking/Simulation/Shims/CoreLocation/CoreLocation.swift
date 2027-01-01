import Foundation

public typealias CLLocationDistance = Double

public struct CLLocationCoordinate2D: Sendable {
    public var latitude: Double
    public var longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public final class CLLocation: Sendable {
    public let coordinate: CLLocationCoordinate2D
    public let altitude, horizontalAccuracy, verticalAccuracy, course, courseAccuracy, speed, speedAccuracy: Double
    public let timestamp: Date

    public init(
        coordinate: CLLocationCoordinate2D, altitude: Double, horizontalAccuracy: Double, verticalAccuracy: Double,
        course: Double, courseAccuracy: Double, speed: Double, speedAccuracy: Double, timestamp: Date
    ) {
        self.coordinate = coordinate
        self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy
        self.course = course
        self.courseAccuracy = courseAccuracy
        self.speed = speed
        self.speedAccuracy = speedAccuracy
        self.timestamp = timestamp
    }

    public convenience init(latitude: Double, longitude: Double) {
        self.init(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), altitude: 0, horizontalAccuracy: 0,
            verticalAccuracy: -1, course: -1, courseAccuracy: -1, speed: -1, speedAccuracy: -1, timestamp: Date()
        )
    }

    public func distance(from other: CLLocation) -> Double {
        let radians = Double.pi / 180, a = coordinate, b = other.coordinate
        let height = pow(sin((b.latitude - a.latitude) * radians / 2), 2)
            + cos(a.latitude * radians) * cos(b.latitude * radians) * pow(sin((b.longitude - a.longitude) * radians / 2), 2)
        return 2 * 6_371_008.8 * asin(min(1, height.squareRoot()))
    }
}

// What follows only has to compile. The made-up phone takes its place.

public enum CLAuthorizationStatus: Sendable { case notDetermined, restricted, denied, authorizedAlways, authorizedWhenInUse }
public enum CLAccuracyAuthorization: Sendable { case fullAccuracy, reducedAccuracy }

open class CLRegion: @unchecked Sendable {
    public let identifier: String
    public var notifyOnEntry = true, notifyOnExit = true
    init(identifier: String) { self.identifier = identifier }
}

public final class CLCircularRegion: CLRegion, @unchecked Sendable {
    public init(center: CLLocationCoordinate2D, radius: Double, identifier: String) { super.init(identifier: identifier) }
}

public final class CLVisit: Sendable {}

public protocol CLLocationManagerDelegate: AnyObject {}

public final class CLLocationManager: @unchecked Sendable {
    public weak var delegate: (any CLLocationManagerDelegate)?
    public var authorizationStatus = CLAuthorizationStatus.notDetermined
    public var accuracyAuthorization = CLAccuracyAuthorization.fullAccuracy
    public var maximumRegionMonitoringDistance = 1000.0
    public var monitoredRegions: Set<Never> = []
    public var location: CLLocation?
    public init() {}
    public static func locationServicesEnabled() -> Bool { false }
    public static func significantLocationChangeMonitoringAvailable() -> Bool { false }
    public static func isMonitoringAvailable(for region: CLRegion.Type) -> Bool { false }
    public func requestWhenInUseAuthorization() {}
    public func requestAlwaysAuthorization() {}
    public func startMonitoringSignificantLocationChanges() {}
    public func stopMonitoringSignificantLocationChanges() {}
    public func startMonitoringVisits() {}
    public func stopMonitoringVisits() {}
    public func startMonitoring(for region: CLRegion) {}
    public func stopMonitoring(for region: Never) {}
}

extension Never { public var identifier: String { fatalError() } }

public struct CLLocationUpdate: Sendable {
    public enum LiveConfiguration: Sendable { case `default` }
    public let location: CLLocation?
    public let stationary, authorizationDenied, authorizationRestricted, authorizationDeniedGlobally: Bool
    public let locationUnavailable, accuracyLimited, serviceSessionRequired, insufficientlyInUse: Bool
    public static func liveUpdates(_ configuration: LiveConfiguration) -> AsyncStream<CLLocationUpdate> { AsyncStream { $0.finish() } }
}

public final class CLBackgroundActivitySession: Sendable {
    public init() {}
    public func invalidate() {}
}

public final class CLServiceSession: Sendable {
    public enum Authorization: Sendable { case always }
    public struct Diagnostic: Sendable { public let alwaysAuthorizationDenied, authorizationRequestInProgress: Bool }
    public init(authorization: Authorization) {}
    public var diagnostics: AsyncStream<Diagnostic> { AsyncStream { $0.finish() } }
    public func invalidate() {}
}
