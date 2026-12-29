import Foundation
import Observation

/// People who agreed to see each other: a family, or friends on a trip.
struct SharingGroup: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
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
    let sharing: Sharing
    var movement = Movement.unknown
    /// Nil unless they share right now. Never keep showing where someone was before they paused.
    var position: Position?
    var batteryPercent: Int?
    /// When their phone last got through. A resting phone can be connected without new points.
    var lastConnected: Date?

    var initial: String { name.first.map { String($0).uppercased() } ?? "?" }
    var activity: String { movement == .unknown ? "Sharing" : movement.title }

    func isLive(now: Date) -> Bool {
        guard sharing == .on, let position else { return false }
        if now.timeIntervalSince(position.seenAt) < Self.liveInterval { return true }
        guard movement == .stationary, let lastConnected else { return false }
        return now.timeIntervalSince(lastConnected) < Self.liveInterval
    }

    func detail(now: Date) -> String {
        switch sharing {
        case .paused: return "Paused"
        case .waiting: return "Waiting"
        case .on:
            guard let position else { return "Waiting" }
            return isLive(now: now) ? activity : RecordingStatus.age(position.seenAt, now: now)
        }
    }

    /// Only what their phone reported. Otherwise nil, never a guess.
    func reason(now: Date) -> String? {
        guard sharing == .on, position != nil, !isLive(now: now) else { return nil }
        if let batteryPercent, batteryPercent <= 10 {
            return "Phone battery was at \(batteryPercent)%. It may have turned off."
        }
        return lastConnected.map { "Their phone last connected \(RecordingStatus.age($0, now: now))." }
    }
}

/// The seam for the backend. Views read this and nothing else about other people.
@MainActor
protocol PeopleSource: AnyObject {
    /// True while the people are made up. Every screen that shows one must say so.
    var isSample: Bool { get }
    var sync: SyncStatus { get }
    var groups: [SharingGroup] { get }

    func people(in group: SharingGroup.ID, near you: DayJournal.Point?, now: Date) -> [Person]
    /// The day someone shares with this group, or nil when it isn't available.
    func day(of person: Person) -> (any SavedHistory)?
    /// Whether this group can see you. Always your own choice.
    func isSharing(with group: SharingGroup.ID) -> Bool
    func setSharing(_ sharing: Bool, with group: SharingGroup.ID)
}

/// Made-up groups, placed around your own position until real sharing exists.
@Observable @MainActor
final class SamplePeople: PeopleSource {
    let isSample = true
    let sync = SyncStatus.localOnly
    let groups = [SharingGroup(id: UUID(), name: "Family"), SharingGroup(id: UUID(), name: "Day trip")]
    private var paused: Set<SharingGroup.ID> = []
    private let ids = (0..<5).map { _ in UUID() }

    func isSharing(with group: SharingGroup.ID) -> Bool { !paused.contains(group) }

    func setSharing(_ sharing: Bool, with group: SharingGroup.ID) {
        if sharing { paused.remove(group) } else { paused.insert(group) }
    }

    func day(of person: Person) -> (any SavedHistory)? {
        person.position.map { SampleDay(endingAt: $0.point, until: .now) }
    }

    func people(in group: SharingGroup.ID, near you: DayJournal.Point?, now: Date) -> [Person] {
        func person(_ index: Int, _ name: String, north: Double, east: Double, accuracy: Double = 12,
                    minutes: Double, _ movement: Movement, battery: Int = 70) -> Person {
            let seen = now.addingTimeInterval(-minutes * 60)
            let position = you.map { Person.Position(point: $0.moved(north: north, east: east), accuracy: accuracy, seenAt: seen) }
            return Person(id: ids[index], name: name, sharing: position == nil ? .waiting : .on, movement: movement,
                          position: position, batteryPercent: battery, lastConnected: seen)
        }
        if group == groups[0].id {
            return [
                person(0, "Rosa", north: 420, east: 310, minutes: 0.5, .walking),
                person(1, "Theo", north: -260, east: -380, accuracy: 140, minutes: 18, .unknown, battery: 3),
                Person(id: ids[2], name: "Inês", sharing: .paused)
            ]
        }
        return [
            person(3, "Sam", north: 90, east: -210, minutes: 0.5, .stationary),
            person(4, "Noor", north: 610, east: -120, minutes: 1, .automotive)
        ]
    }
}

extension DayJournal.Point {
    func moved(north: Double, east: Double) -> Self {
        let shrink = max(0.1, cos(latitude * .pi / 180))
        return Self(latitude: min(90, max(-90, latitude + north / 111_320)),
                    longitude: min(180, max(-180, longitude + east / (111_320 * shrink))))
    }
}
