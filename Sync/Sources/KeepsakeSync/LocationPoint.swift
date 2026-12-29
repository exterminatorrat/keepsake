import Foundation

/// One measured location, in the words the database uses.
public struct LocationPoint: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var recordingID: UUID?
    public let observedAt: Date
    public let latitude: Double
    public let longitude: Double
    public let horizontalAccuracy: Double
    public var altitude: Double?
    public var verticalAccuracy: Double?
    public var speed: Double?
    public var course: Double?
    public var stationary: Bool
    public var quality: String?
    public var movement: String?
    public var breakBefore: String?

    public init(
        id: UUID, recordingID: UUID? = nil, observedAt: Date, latitude: Double, longitude: Double,
        horizontalAccuracy: Double, altitude: Double? = nil, verticalAccuracy: Double? = nil,
        speed: Double? = nil, course: Double? = nil, stationary: Bool = false,
        quality: String? = nil, movement: String? = nil, breakBefore: String? = nil
    ) {
        self.id = id
        self.recordingID = recordingID
        self.observedAt = observedAt
        self.latitude = latitude
        self.longitude = longitude
        self.horizontalAccuracy = horizontalAccuracy
        self.altitude = altitude
        self.verticalAccuracy = verticalAccuracy
        self.speed = speed
        self.course = course
        self.stationary = stationary
        self.quality = quality
        self.movement = movement
        self.breakBefore = breakBefore
    }

    enum CodingKeys: String, CodingKey {
        case id, latitude, longitude, altitude, speed, course, stationary, quality, movement
        case recordingID = "recording_id"
        case observedAt = "observed_at"
        case horizontalAccuracy = "horizontal_accuracy"
        case verticalAccuracy = "vertical_accuracy"
        case breakBefore = "break_before"
    }

    /// JSON has no way to write NaN or infinity, so such a point could never be sent.
    var isUsable: Bool {
        [latitude, longitude, horizontalAccuracy, observedAt.timeIntervalSince1970].allSatisfy(\.isFinite)
    }

    var withoutUnwritableNumbers: LocationPoint {
        var copy = self
        copy.altitude = altitude.flatMap { $0.isFinite ? $0 : nil }
        copy.verticalAccuracy = verticalAccuracy.flatMap { $0.isFinite ? $0 : nil }
        copy.speed = speed.flatMap { $0.isFinite ? $0 : nil }
        copy.course = course.flatMap { $0.isFinite ? $0 : nil }
        return copy
    }
}

public struct DeviceState: Codable, Equatable, Sendable {
    /// 0 to 1, or nil when unknown.
    public var batteryLevel: Double?
    public var batteryCharging: Bool?
    public var lowPower: Bool?

    public init(batteryLevel: Double? = nil, batteryCharging: Bool? = nil, lowPower: Bool? = nil) {
        self.batteryLevel = batteryLevel
        self.batteryCharging = batteryCharging
        self.lowPower = lowPower
    }

    enum CodingKeys: String, CodingKey {
        case batteryLevel = "battery_level"
        case batteryCharging = "battery_charging"
        case lowPower = "low_power"
    }
}

/// The phone's own saved history, in the order it was saved.
/// The tracker's `savedSamples`, `savedState` and `savedEvents` provide this.
public protocol LocationFeed: Sendable {
    /// Saved locations after a sequence number, in ascending order. Empty when there are no more.
    func points(after sequence: Int64, limit: Int) async throws -> [SavedPoint]
    func state() async throws -> FeedState
}

public struct SavedPoint: Equatable, Sendable {
    public let sequence: Int64
    public let point: LocationPoint

    public init(sequence: Int64, point: LocationPoint) {
        self.sequence = sequence
        self.point = point
    }
}

public struct FeedState: Equatable, Sendable {
    /// The highest sequence ever used. Never goes down.
    public let lastSequence: Int64
    /// Everything up to here was cleared by the person.
    public let clearedThrough: Int64

    public init(lastSequence: Int64, clearedThrough: Int64) {
        self.lastSequence = lastSequence
        self.clearedThrough = clearedThrough
    }
}
