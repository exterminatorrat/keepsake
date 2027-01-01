import CoreLocation
import Foundation
import UIKit

/// People who agreed to see each other: a family, or friends on a trip.
struct SharingGroup: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    /// You included.
    let memberCount: Int
    /// A trip ends one day. A standing group, like a family, doesn't.
    var isTrip = false
    /// Only the owner can invite, remove people and end a trip.
    var isOwner = false
    /// How many past days this group can see of yours. 0 is none, nil is everything you shared.
    var historyDays: Int? = 7

    var members: String { "\(memberCount) \(memberCount == 1 ? "member" : "members")" }
}

/// The code that lets someone in. It works for everyone who has it until it expires.
struct GroupInvite: Equatable, Codable, Sendable {
    let code: String
    let expiresAt: Date

    /// "ABCD 2345" is easier to read out than eight letters in a row.
    var spaced: String { "\(code.prefix(4)) \(code.dropFirst(4))" }
}

/// Why something with a group or an account didn't happen, in words for the person who tried.
enum GroupProblem: Error, Equatable {
    case notSetUp, offline, signInNeeded, expiredCode, tooManyAttempts, groupFull, tooManyGroups, notAllowed, failed

    var message: String {
        switch self {
        case .notSetUp: "This build isn’t connected to a Keepsake server yet."
        case .offline: "You’re offline. Try again when you have a connection."
        case .signInNeeded: "Your sign-in ended. Sign in again to continue."
        case .expiredCode: "This invite expired. Ask for a new code."
        case .tooManyAttempts: "Too many tries. Wait a few minutes, then try again."
        case .groupFull: "This group is full."
        case .tooManyGroups: "You’re in as many groups as Keepsake allows. Leave one first."
        case .notAllowed: "This isn’t possible anymore. The group may have changed."
        case .failed: "That didn’t work. Please try again."
        }
    }
}

/// You, as your groups know you.
struct YourAccount: Equatable, Sendable {
    let email: String
    let name: String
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
    /// Your own name, while you are called You.
    var ownName: String?
    let sharing: Sharing
    /// When they paused, if that is known.
    var pausedAt: Date?
    var movement = Movement.unknown
    /// Nil unless they share right now. Never keep showing where someone was before they paused.
    var position: Position?
    var batteryPercent: Int?
    /// When their phone last got through. A resting phone can be connected without new points.
    var lastConnected: Date?
    var timeZone = TimeZone.current
    /// Which stand-in picture to draw until people have photos.
    var look = 0
    var isOwner = false
    /// Whether they let this group see their past days.
    var showsDays = true
    /// How many of their days this group can open. 0 is none, nil is everything they shared.
    var historyDays: Int? = 7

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

/// The seam for the backend. Views read this and nothing else about other people and groups.
@MainActor
protocol PeopleSource: AnyObject {
    /// A sample's own clock. Nil means the real time.
    var now: Date? { get }
    var sync: SyncStatus { get }
    var groups: [SharingGroup] { get }

    /// Everyone in the group except you.
    func people(in group: SharingGroup.ID) -> [Person]
    /// Whether a group's people have been on this iPhone at least once.
    func knows(_ group: SharingGroup.ID) -> Bool
    /// Asks about the people in every group, not just the one on the map.
    func lookAround() async
    func places(in group: SharingGroup.ID) -> [SavedPlace]
    /// The days someone shares with this group, or nil when they don't.
    func history(of person: Person.ID, in group: SharingGroup.ID) -> (any SavedHistory)?
    /// Known street names, so a made-up day never asks Apple about them.
    func road(near point: DayJournal.Point) -> String?
    /// A known address, for the same reason.
    func address(near point: DayJournal.Point) -> Address?
    /// How full your own phone's battery is, in percent. Nil when it doesn't say.
    var yourBattery: Int? { get }
    /// Whether this group can see you. Always your own choice.
    func isSharing(with group: SharingGroup.ID) -> Bool
    func setSharing(_ sharing: Bool, with group: SharingGroup.ID)

    /// Nil when nobody is signed in.
    var account: YourAccount? { get }
    /// Keeps a group's people current until the task that called it ends.
    func watch(_ group: SharingGroup.ID) async
    /// Asks again right away, for a tap on Try again.
    func refresh() async
    /// When the server last answered. Nil without a server.
    var refreshedAt: Date? { get }
    func create(_ name: String, isTrip: Bool) async throws -> SharingGroup.ID
    func join(_ code: String) async throws -> SharingGroup.ID
    /// Joins, and says everything that is known about how it went.
    func answer(to code: String) async -> JoinAnswer
    /// The code that still works, or a new one that ends it.
    func invite(to group: SharingGroup.ID, renew: Bool) async throws -> GroupInvite
    func leave(_ group: SharingGroup.ID) async throws
    func remove(_ person: Person.ID, from group: SharingGroup.ID) async throws
    func endTrip(_ group: SharingGroup.ID) async throws
    func shareHistory(days: Int?, with group: SharingGroup.ID) async throws
    func rename(_ name: String) async throws
    func signOut() async throws
}

/// What a source without a server answers.
extension PeopleSource {
    func address(near point: DayJournal.Point) -> Address? { nil }
    var yourBattery: Int? {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled { device.isBatteryMonitoringEnabled = true }
        return device.batteryLevel < 0 ? nil : Int((device.batteryLevel * 100).rounded())
    }
    var account: YourAccount? { nil }
    func knows(_ group: SharingGroup.ID) -> Bool { !people(in: group).isEmpty }
    func lookAround() async {}
    func watch(_ group: SharingGroup.ID) async {}
    func refresh() async {}
    var refreshedAt: Date? { nil }
    func create(_ name: String, isTrip: Bool) async throws -> SharingGroup.ID { throw GroupProblem.notSetUp }
    func join(_ code: String) async throws -> SharingGroup.ID { throw GroupProblem.notSetUp }
    func answer(to code: String) async -> JoinAnswer { await answer(byJoining: code) }
    func invite(to group: SharingGroup.ID, renew: Bool) async throws -> GroupInvite { throw GroupProblem.notSetUp }
    func leave(_ group: SharingGroup.ID) async throws { throw GroupProblem.notSetUp }
    func remove(_ person: Person.ID, from group: SharingGroup.ID) async throws { throw GroupProblem.notSetUp }
    func endTrip(_ group: SharingGroup.ID) async throws { throw GroupProblem.notSetUp }
    func shareHistory(days: Int?, with group: SharingGroup.ID) async throws { throw GroupProblem.notSetUp }
    func rename(_ name: String) async throws { throw GroupProblem.notSetUp }
    func signOut() async throws { throw GroupProblem.notSetUp }
}

extension PeopleSource {
    /// The one in a group that nobody else may be in yet is you.
    func facts(_ group: SharingGroup) -> GroupFacts {
        var time: String?
        if case .offline = sync { time = refreshedAt.map { Words.recent($0, now: now ?? .now, .current) } }
        return GroupFacts(memberCount: group.memberCount, others: knows(group.id) ? people(in: group.id) : nil, youShare: isSharing(with: group.id), lastAnswer: time)
    }
}

extension DayJournal.Point {
    /// Where to draw it. Stored and shared points are never moved, only Apple's map of mainland China is.
    var coordinate: CLLocationCoordinate2D { MapCoordinate.display(latitude: latitude, longitude: longitude) }

    func meters(to other: Self) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

extension RouteSample {
    var point: DayJournal.Point { DayJournal.Point(latitude: latitude, longitude: longitude) }
}
