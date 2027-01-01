import CoreGraphics
import Foundation

/// Everyone's day under each other: one lane for each person, all on one scale of time.
/// Lanes come in one by one. A person whose day isn't here yet already has one.
struct GroupDay: Equatable, Sendable {
    enum State: Equatable, Sendable { case loading, failed, notShared, ready }

    struct Lane: Equatable, Identifiable, Sendable {
        let person: Person
        let state: State
        /// A moment in this person's own day, to load it with.
        let date: Date
        /// Nil until the day is here.
        let list: DayList?
        let ground: DayGround
        /// "Walking 12 min", "Cycling 10.6 km, Walking 1.2 km" or "Days aren’t shared"
        let words: String
        var id: Person.ID { person.id }

        /// The same words for the minute under a finger, as far as the day knows.
        func words(at x: CGFloat) -> String {
            guard let list, let date = ground.date(at: x), let row = list.row(at: date), x < ground.frame.now || ground.isFinished else { return words }
            guard row.sort == .journey, let movement = row.movement?.now else { return row.title }
            return "\(movement) \(Words.duration(date.timeIntervalSince(row.start)))"
        }
    }

    private(set) var lanes: [Lane] = []
    /// When every lane begins today. On a day that is over each one begins at this hour of its own day.
    let begin: Date
    /// The hours under the lanes. Time runs evenly here.
    private(set) var hours: [DayGround.Mark] = []
    let isFinished: Bool

    /// `day` is a moment in the day you picked, by your iPhone's calendar. `frame` is one lane's.
    /// `previous` is what was shown before, whose lists keep their rows.
    @MainActor
    init(_ members: [Person], in group: SharingGroup.ID, on day: Date, activities: Activities, frame: DayGround.Frame, calendar: Calendar = .current,
         after previous: GroupDay? = nil) {
        let now = activities.now, places = activities.people.places(in: group), roads = activities.roads
        let yours = DaySpan(day, now: now, calendar: calendar), you = members.last { $0.isYou }?.position?.point
        isFinished = yours.isFinished
        var read: [(person: Person, date: Date, state: State, list: DayList?)] = []
        for person in Self.order(members, now: now) {
            let date = yours.isFinished ? Self.noon(of: day, by: calendar, for: person.calendar) : now
            let list = activities.list(person, in: group, on: date, after: previous?.lanes.first { $0.id == person.id }?.list)
            let state: State = switch activities.day(person, in: group, on: date) {
            case .loading: person.showsDays || person.isYou ? .loading : .notShared
            case .failed: .failed
            case .notShared: .notShared
            case .ready: list == nil ? .loading : .ready
            }
            read.append((person, date, state, state == .ready ? list : nil))
        }

        // The earliest hour anybody needs. On a past day that is an hour of the clock, because everyone has their own midnight.
        let lists = read.compactMap { $0.list }
        let early = lists.map { DayGround.begin($0).timeIntervalSince($0.span.start) }.min() ?? 6 * 3600
        let first = lists.map { DayGround.begin($0) }.min()
        let usual = yours.isFinished ? yours.start.addingTimeInterval(early) : first ?? DayGround.begin(DayLine(legs: []), now: now, calendar: calendar)
        begin = usual
        let finished = yours.isFinished
        lanes = read.map { lane in
            var ground = DayGround(in: frame)
            if let list = lane.list { ground = DayGround(lane: list, in: frame, from: finished ? list.span.start.addingTimeInterval(early) : usual) }
            return Lane(person: lane.person, state: lane.state, date: lane.date, list: lane.list, ground: ground,
                        words: Self.words(lane.person, lane.state, lane.list) { journal in
                            PersonFact(lane.person, journal: journal, places: places, roads: roads, you: you, now: now).state
                        })
        }
        hours = Self.hours(from: usual, to: yours.limit, width: finished ? frame.width : frame.now, calendar: calendar)
    }

    /// Loads the lanes from the top down, each one shown as soon as it is there. Ends with the task that called it.
    @MainActor
    func load(_ activities: Activities, in group: SharingGroup.ID) async {
        for lane in lanes where !Task.isCancelled { await activities.load(lane.person, in: group, on: lane.date) }
    }

    /// Whoever moves comes first, then whoever is still, then those whose days are closed, and you last.
    /// Nothing here depends on what has loaded, so nobody changes places when a day comes in.
    static func order(_ members: [Person], now: Date) -> [Person] {
        func rank(_ person: Person) -> Int { person.isYou ? 2 : person.showsDays ? 0 : 1 }
        return members.inOrder(now: now).enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// The same date in someone else's calendar.
    static func noon(of day: Date, by calendar: Calendar, for other: Calendar) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = 12
        return other.date(from: parts) ?? day
    }

    private static func words(_ person: Person, _ state: State, _ list: DayList?, now: (DayJournal) -> String) -> String {
        switch state {
        case .notShared: return "Days aren’t shared"
        case .failed: return "Couldn’t load"
        case .loading: return ""
        case .ready: break
        }
        guard let list else { return "" }
        // Today the newest thing anybody knows matters more than how far someone went.
        if !list.span.isFinished { return now(list.journal) }
        guard !list.isEmpty else { return person.isYou ? "Nothing recorded" : "Nothing shared" }
        let distances = DayHeader.distances(list.journal)
        guard distances.isEmpty else { return distances.map { "\($0.title) \($0.text)" }.joined(separator: ", ") }
        return DayHeader(list, name: nil).time ?? list.rows[0].time
    }

    /// Whole hours on one even scale, four or five of them.
    static func hours(from start: Date, to end: Date, width: CGFloat, calendar: Calendar) -> [DayGround.Mark] {
        let total = end.timeIntervalSince(start)
        guard total > 0, let first = calendar.dateInterval(of: .hour, for: start) else { return [] }
        let step = [1, 2, 3, 4, 6].first { total / 3600 / Double($0) <= 4.6 } ?? 6
        var marks: [DayGround.Mark] = [], hour = first.start == start ? start : first.end
        while hour < end {
            marks.append(.init(date: hour, x: width * hour.timeIntervalSince(start) / total))
            hour = hour.addingTimeInterval(Double(step) * 3600)
        }
        return marks
    }
}
