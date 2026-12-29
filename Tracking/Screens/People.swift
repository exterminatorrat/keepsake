import CoreLocation
import Foundation

/// People who agreed to see each other: a family, or friends on a trip.
struct SharingGroup: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    /// You included.
    let memberCount: Int
}

struct SavedPlace: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case home, school, other }

    let name: String
    let kind: Kind
    let point: DayJournal.Point
    var radius: Double = 120

    func contains(_ other: DayJournal.Point) -> Bool { point.meters(to: other) <= radius }
}

/// Someone in a group. A position always carries its age, because a pin without one reads as live.
struct Person: Identifiable, Hashable, Sendable {
    enum Sharing: Hashable, Sendable {
        case on, paused
        /// Nothing has arrived since they joined or resumed.
        case waiting
    }

    struct Position: Hashable, Sendable {
        let point: DayJournal.Point
        let accuracy: Double
        let seenAt: Date
    }

    static let liveInterval: TimeInterval = 5 * 60

    let id: UUID
    let name: String
    var isYou = false
    let sharing: Sharing
    var movement = Movement.unknown
    /// Nil unless they share right now. Never keep showing where someone was before they paused.
    var position: Position?
    var batteryPercent: Int?
    /// When their phone last got through. A resting phone can be connected without new points.
    var lastConnected: Date?
    var timeZone = TimeZone.current
    /// Which stand-in picture to draw until people have photos.
    var look = 0

    var calendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return calendar
    }

    func isLive(now: Date) -> Bool {
        guard sharing == .on, let position else { return false }
        if now.timeIntervalSince(position.seenAt) < Self.liveInterval { return true }
        guard movement == .stationary, let lastConnected else { return false }
        return now.timeIntervalSince(lastConnected) < Self.liveInterval
    }
}

/// The seam for the backend. Views read this and nothing else about other people.
@MainActor
protocol PeopleSource: AnyObject {
    /// A sample's own clock. Nil means the real time.
    var now: Date? { get }
    var sync: SyncStatus { get }
    var groups: [SharingGroup] { get }

    /// Everyone in the group except you.
    func people(in group: SharingGroup.ID) -> [Person]
    func places(in group: SharingGroup.ID) -> [SavedPlace]
    /// The days someone shares with this group, or nil when they don't.
    func history(of person: Person.ID, in group: SharingGroup.ID) -> (any SavedHistory)?
    /// Known street names, so a made-up day never asks Apple about them.
    func road(near point: DayJournal.Point) -> String?
    /// Whether this group can see you. Always your own choice.
    func isSharing(with group: SharingGroup.ID) -> Bool
    func setSharing(_ sharing: Bool, with group: SharingGroup.ID)
}

extension DayJournal.Point {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    func meters(to other: Self) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

extension RouteSample {
    var point: DayJournal.Point { DayJournal.Point(latitude: latitude, longitude: longitude) }
}
