import Foundation

/// What a list says about someone in a few words. Only what is known: no cause is ever guessed.
struct PersonFact: Equatable, Sendable {
    /// For a face in a strip, with room for a word or two.
    let short: String
    /// Where they are.
    let place: String
    /// How far from you in meters. Nil for you, and without both places.
    var meters: Double?
    let state: String
    /// The state as someone would say it.
    let spoken: String
    let badge: Badge?
    /// Nobody can say that this is where they are now.
    var isDashed = false

    var distance: String? { meters.map(Words.away) }
    /// The one thing that is not written in the same gray as the rest.
    var isWarning: Bool { badge == .lowBattery && !isDashed }
    static let lowBattery = 20

    @MainActor
    init(_ person: Person, journal: DayJournal?, places: [SavedPlace], roads: RoadNames, you: DayJournal.Point?, now: Date) {
        func since(_ date: Date) -> String { "Since \(Words.recent(date, now: now, person.timeZone))" }
        guard person.sharing != .paused else {
            let state = person.pausedAt.map(since) ?? ""
            self.init(short: "Paused", place: "Sharing paused", state: state, spoken: state.lowercased(), badge: .paused, isDashed: true)
            return
        }
        guard let position = person.position else {
            self.init(short: "No place yet", place: "No location yet", state: "", spoken: "", badge: nil, isDashed: true)
            return
        }
        let battery = person.batteryPercent.flatMap { $0 <= Self.lowBattery ? "Battery \($0)%" : nil }
        let near = places.first { $0.contains(position.point) }?.name ?? roads.near(position.point)
        let meters = person.isYou ? nil : you.map { position.point.meters(to: $0) }
        guard person.isLive(now: now) else {
            let isToday = person.calendar.isDate(position.seenAt, inSameDayAs: now)
            let state = "Last seen \(isToday ? Words.recent(position.seenAt, now: now, person.timeZone) : Words.day(position.seenAt, person.timeZone))"
            self.init(short: "Last seen", place: near, meters: meters, state: state, spoken: state.lowercased(), badge: battery == nil ? nil : .lowBattery, isDashed: true)
            return
        }
        let last = journal?.entries.last
        if let badge = Badge(person.movement), let word = person.movement.now {
            // The day's own words for it, when they agree about what it is.
            let start: Date? = if case .journey(let journey)? = last?.kind, journey.movement == person.movement { last?.start } else { nil }
            let time = start.map { now.timeIntervalSince($0) }
            self.init(short: word, place: roads.name(near: position.point) ?? near, meters: meters,
                      state: time.map { "\(word) \(Words.duration($0))" } ?? word,
                      spoken: time.map { "\(word.lowercased()) for \(Words.spoken($0))" } ?? word.lowercased(), badge: badge)
            return
        }
        var here = person.movement == .stationary ? "Still" : "Sharing"
        if let last, case .stop = last.kind {
            here = last.start.timeIntervalSince(person.calendar.startOfDay(for: now)) > 60 ? since(last.start) : "All day"
        }
        self.init(short: battery ?? (person.movement == .stationary ? "Still" : "Sharing"), place: near, meters: meters,
                  state: battery ?? here, spoken: battery.map { "\($0.lowercased()), \(here.lowercased())" } ?? here.lowercased(), badge: battery == nil ? nil : .lowBattery)
    }

    private init(short: String, place: String, meters: Double? = nil, state: String, spoken: String, badge: Badge?, isDashed: Bool = false) {
        self.short = short
        self.place = place
        self.meters = meters
        self.state = state
        self.spoken = spoken
        self.badge = badge
        self.isDashed = isDashed
    }
}

extension Movement {
    /// What someone is doing right now. Nil when they aren't going anywhere that is known.
    var now: String? {
        switch self {
        case .walking: "Walking"
        case .running: "Running"
        case .cycling: "Cycling"
        case .automotive: "In a car"
        case .stationary, .unknown: nil
        }
    }
}

/// The order people were last shown in, which stays while a finger holds the list.
@MainActor
final class PeopleOrder {
    private var ids: [Person.ID] = []

    func arrange(_ people: [Person], now: Date, isHeld: Bool) -> [Person] {
        if isHeld, Set(ids) == Set(people.map(\.id)) {
            return ids.compactMap { id in people.first { $0.id == id } }
        }
        let sorted = people.inOrder(now: now)
        ids = sorted.map(\.id)
        return sorted
    }
}

extension [Person] {
    /// Whoever is on the move comes first and you come last. Nobody else changes places.
    func inOrder(now: Date) -> [Person] {
        func rank(_ person: Person) -> Int {
            if person.isYou { return 3 }
            guard person.isLive(now: now) else { return 2 }
            return person.movement.now == nil ? 1 : 0
        }
        return enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// The news about a group, as long as it may be and then shorter.
    func headlines(now: Date) -> [String] {
        let moving = filter { $0.isLive(now: now) && $0.movement.now != nil }
        guard let first = moving.first else { return ["Everyone is still"] }
        let count = "\(moving.count) on the move"
        switch moving.count {
        case 1: return ["\(first.name) \(first.isYou ? "are" : "is") on the move", count]
        case 2: return ["\(first.name) and \(moving[1].isYou ? "you" : moving[1].name) are on the move", count]
        default: return [count]
        }
    }
}

extension Words {
    /// "8:30" for a time within the last twelve hours, which needs no AM or PM.
    static func recent(_ date: Date, now: Date, _ zone: TimeZone) -> String {
        let full = time(date, zone)
        guard abs(now.timeIntervalSince(date)) < 12 * 3600 else { return full }
        return full.split(separator: "\u{A0}").first.map(String.init) ?? full
    }

    static func away(_ meters: Double) -> String { meters < 50 ? "Nearby" : distance(meters) }

    /// "1.2 kilometers away"
    static func spokenAway(_ meters: Double) -> String {
        guard meters >= 50 else { return "nearby" }
        return Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .wide, usage: .road)) + " away"
    }

    /// "1 hour, 12 minutes"
    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(60, (seconds / 60).rounded() * 60)).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }
}
