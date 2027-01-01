import Foundation
import Observation

/// Reads days and keeps them, so moving between screens never reads the same day twice.
@Observable @MainActor
final class Activities {
    enum Day: Equatable {
        case loading, failed, notShared
        case ready([ActivityItem])
    }

    private struct Key: Hashable {
        let person: Person.ID
        let group: SharingGroup.ID
        let day: Date
    }

    static let you = UUID(uuidString: "00000000-0000-4000-8000-0000000000FF")!

    @ObservationIgnored let people: any PeopleSource
    @ObservationIgnored let yours: any SavedHistory
    let roads: RoadNames
    private var days: [Key: Day] = [:]
    private var journals: [Key: DayJournal] = [:]
    /// Made once from each day that was read, so a list can draw everyone's.
    private var lines: [Key: DayLine] = [:]

    init(people: any PeopleSource, yours: any SavedHistory) {
        self.people = people
        self.yours = yours
        roads = RoadNames(known: { [weak people] in people?.road(near: $0) }, address: { [weak people] in people?.address(near: $0) })
    }

    var now: Date { people.now ?? .now }

    private func key(_ person: Person, _ group: SharingGroup.ID, _ date: Date) -> Key {
        // Your own days don't depend on who is looking.
        Key(person: person.id, group: person.isYou ? Self.you : group, day: person.calendar.startOfDay(for: date))
    }

    func day(_ person: Person, in group: SharingGroup.ID, on date: Date) -> Day {
        days[key(person, group, date)] ?? .loading
    }

    func journal(_ person: Person, in group: SharingGroup.ID, on date: Date) -> DayJournal? {
        journals[key(person, group, date)]
    }

    func line(_ person: Person, in group: SharingGroup.ID, on date: Date) -> DayLine? {
        lines[key(person, group, date)]
    }

    /// `again` is for a day that couldn't be read. Until it is there, it is being waited for.
    func load(_ person: Person, in group: SharingGroup.ID, on date: Date, again: Bool = false) async {
        let key = key(person, group, date)
        if again { days[key] = nil }
        guard let history = person.isYou ? yours : people.history(of: person.id, in: group) else {
            days[key] = .notShared
            return
        }
        do {
            let journal = try await history.journal(on: date, calendar: person.calendar)
            guard journals[key] != journal || days[key] == nil || days[key] == .failed else { return }
            journals[key] = journal
            lines[key] = DayLine(journal)
            days[key] = .ready(journal.items(for: person, places: people.places(in: group)))
        } catch {
            // A failed refresh keeps what is already on screen.
            if !Task.isCancelled, journals[key] == nil { days[key] = .failed }
        }
    }

    func load(_ members: [Person], in group: SharingGroup.ID, on date: Date) async {
        for person in members { await load(person, in: group, on: date) }
    }

    /// The group's day, newest first, or nil while the first reading is under way.
    func feed(_ members: [Person], in group: SharingGroup.ID, on date: Date) -> [ActivityItem]? {
        var items: [ActivityItem] = []
        var isLoading = false
        for person in members {
            switch day(person, in: group, on: date) {
            case .ready(let day): items += day
            case .loading: isLoading = true
            case .failed, .notShared: break
            }
        }
        return items.isEmpty && isLoading ? nil : items.sorted { $0.start > $1.start }
    }
}

extension [ActivityItem] {
    /// Today in full. A departure is already the start of the journey card above it.
    var cards: [ActivityItem] { filter { if case .left = $0.kind { false } else { true } } }

    /// Earlier days in the feed are only comings and goings. The whole day is one tap away.
    var highlights: [ActivityItem] {
        let visits = filter {
            switch $0.kind {
            case .arrived, .left: true
            default: false
            }
        }
        // Without saved places nobody arrives anywhere, so the journeys tell the day instead.
        return visits.isEmpty ? filter { if case .journey = $0.kind { true } else { false } } : visits
    }
}
