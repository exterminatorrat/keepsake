import CoreLocation
import Foundation
import Observation

/// One line of someone's day, as the feed, the day and the detail screens show it.
struct ActivityItem: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case arrived(SavedPlace)
        case left(SavedPlace, Movement)
        case journey(DayJournal.Journey)
        case stop(DayJournal.Point)
        case gap(DayJournal.GapReason)
    }

    let person: Person
    let start: Date
    let end: Date
    /// They were still there when last heard from, so there is no departure to show.
    let isOngoing: Bool
    let kind: Kind

    var id: String {
        let name = switch kind {
        case .arrived: "arrived"
        case .left: "left"
        case .journey: "journey"
        case .stop: "stop"
        case .gap: "gap"
        }
        return "\(person.id)-\(name)-\(start.timeIntervalSinceReferenceDate)"
    }

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

extension DayJournal {
    /// Oldest first. A stop at a saved place becomes its arrival and departure.
    func items(for person: Person, places: [SavedPlace]) -> [ActivityItem] {
        entries.enumerated().flatMap { index, entry -> [ActivityItem] in
            func item(_ kind: ActivityItem.Kind, start: Date? = nil, ongoing: Bool = false) -> ActivityItem {
                ActivityItem(person: person, start: start ?? entry.start, end: entry.end, isOngoing: ongoing, kind: kind)
            }
            switch entry.kind {
            case .gap(let reason): return [item(.gap(reason))]
            case .journey(let journey): return [item(.journey(journey))]
            case .stop(let stop):
                guard let place = places.first(where: { $0.contains(stop.point) }) else {
                    // Where the day began is a place, not something that happened.
                    return index == 0 ? [] : [item(.stop(stop.point), ongoing: stop.isLast)]
                }
                var items: [ActivityItem] = []
                // The first stop of a day began before midnight or before recording. Its arrival wasn't seen.
                if index > 0 { items.append(item(.arrived(place), ongoing: stop.isLast)) }
                if entries.indices.contains(index + 1), case .journey(let journey) = entries[index + 1].kind {
                    items.append(item(.left(place, journey.movement), start: entry.end))
                }
                return items
            }
        }
    }
}

/// Street names for places nobody saved. Known names come first, then Apple's address lookup, one at a time.
@Observable @MainActor
final class RoadNames {
    private var found: [String: (road: String, address: Address)] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private let known: @MainActor (DayJournal.Point) -> String?
    @ObservationIgnored private let knownAddress: @MainActor (DayJournal.Point) -> Address?

    init(known: @escaping @MainActor (DayJournal.Point) -> String?, address: @escaping @MainActor (DayJournal.Point) -> Address? = { _ in nil }) {
        self.known = known
        knownAddress = address
    }

    func name(near point: DayJournal.Point) -> String? { known(point) ?? look(near: point)?.road }

    /// Everything that is known about a place. A known street stands in for it where nothing more is known.
    func address(near point: DayJournal.Point) -> Address? {
        knownAddress(point) ?? known(point).map { Address(title: $0) } ?? look(near: point)?.address
    }

    /// Whether Apple answered for this place, and not the person's own source.
    func isLookedUp(_ point: DayJournal.Point) -> Bool { knownAddress(point) == nil && known(point) == nil }

    private func look(near point: DayJournal.Point) -> (road: String, address: Address)? {
        // About ten metres. Kept in memory only, since the list itself says where someone has been.
        let key = String(format: "%.4f,%.4f", point.latitude, point.longitude)
        if let known = found[key] { return known }
        if asked.insert(key).inserted {
            queue = Task { [previous = queue] in
                await previous?.value
                let place = try? await CLGeocoder().reverseGeocodeLocation(
                    CLLocation(latitude: point.latitude, longitude: point.longitude)
                ).first
                if let place, let address = Address(place), let road = place.thoroughfare ?? place.subLocality ?? place.locality {
                    found[key] = (road, address)
                }
            }
        }
        return nil
    }

    /// "Along Fulham Road" when most of it was one street, "Cromwell Road → Fulham Road" for a drive between two.
    func title(_ journey: DayJournal.Journey) -> String {
        let points = journey.lines.flatMap { $0 }
        guard let first = points.first, let last = points.last,
              let from = name(near: first), let to = name(near: last) else { return journey.movement.journeyTitle }
        if from == to { return "Along \(from)" }
        if journey.movement != .automotive, let middle = name(near: points.middle) {
            if middle == from || middle == to { return "Along \(middle)" }
        }
        return "\(from) → \(to)"
    }

    /// The one street a journey is named after, for places with room for a single name.
    func road(_ journey: DayJournal.Journey) -> String? {
        let title = title(journey)
        if title.hasPrefix("Along ") { return String(title.dropFirst(6)) }
        return title.split(separator: " → ").last.map(String.init).flatMap { $0 == journey.movement.journeyTitle ? nil : $0 }
    }

    func near(_ point: DayJournal.Point) -> String { name(near: point).map { "Near \($0)" } ?? "Unsaved place" }
}

extension [DayJournal.Point] {
    /// Halfway along the way, however unevenly the points were recorded.
    var middle: DayJournal.Point {
        let lengths = zip(self, dropFirst()).map { $0.meters(to: $1) }
        var left = lengths.reduce(0, +) / 2
        for (index, length) in lengths.enumerated() {
            if left <= length { return self[left * 2 < length ? index : index + 1] }
            left -= length
        }
        return self[count - 1]
    }
}

extension SavedPlace.Kind {
    var icon: String {
        switch self {
        case .home: "row.home"
        case .school: "row.school"
        case .other: "row.place"
        }
    }
}

extension Movement {
    var icon: String { self == .automotive ? "car" : self == .unknown || self == .stationary ? "row.place" : "walk" }

    var began: String {
        switch self {
        case .walking: "Started walking"
        case .running: "Started running"
        case .cycling: "Started cycling"
        case .automotive: "Started driving"
        case .unknown, .stationary: "Started moving"
        }
    }

    var finished: String { began.replacingOccurrences(of: "Started", with: "Finished") }
}

extension DayJournal.GapReason {
    var title: String { self == .notRecording ? "Not recording" : "No location recorded" }
}
