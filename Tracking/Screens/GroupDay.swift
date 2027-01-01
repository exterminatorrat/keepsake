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
        let words: LaneWords
        var id: Person.ID { person.id }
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
        for person in Self.order(members) {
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
                        words: LaneWords(lane.person, lane.state, lane.list, places: places, roads: roads, now: now))
        }
        hours = Self.hours(from: usual, to: yours.limit, width: finished ? frame.width : frame.now, calendar: calendar)
    }

    /// Loads the lanes from the top down, each one shown as soon as it is there. Ends with the task that called it.
    @MainActor
    func load(_ activities: Activities, in group: SharingGroup.ID) async {
        for lane in lanes where !Task.isCancelled { await activities.load(lane.person, in: group, on: lane.date) }
    }

    /// The group's own order with you last, whoever moves, so that nobody changes places.
    static func order(_ members: [Person]) -> [Person] { members.filter { !$0.isYou } + members.filter(\.isYou) }

    /// The same date in someone else's calendar.
    static func noon(of day: Date, by calendar: Calendar, for other: Calendar) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        parts.hour = 12
        return other.date(from: parts) ?? day
    }

    /// Every four hours on one even scale, up to where Now begins.
    static func hours(from start: Date, to end: Date, width: CGFloat, calendar: Calendar) -> [DayGround.Mark] {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return [] }
        return (0..<24).compactMap { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: start) }.filter { calendar.component(.hour, from: $0) % 4 == 2 }
            .map { DayGround.Mark(date: $0, x: width * $0.timeIntervalSince(start) / total) }
            .filter { $0.date >= start && $0.x <= width - 30 }
    }
}

/// What a lane says beside the name. The place is cut where it has to be, the time never.
struct LaneWords: Equatable, Sendable {
    /// "Near Albert Bridge Road", or "In a car"
    let place: String
    /// "since 16:10", or "for 32 min"
    var time = ""

    var all: String { [place, time].filter { !$0.isEmpty }.joined(separator: " ") }
    /// After a name.
    var spoken: String { all.prefix(1).lowercased() + all.dropFirst() }

    @MainActor
    init(_ person: Person, _ state: GroupDay.State, _ list: DayList?, places: [SavedPlace], roads: RoadNames, now: Date) {
        switch state {
        case .notShared: self.init("Days aren’t shared")
        case .failed: self.init("Couldn’t load")
        case .loading: self.init("")
        case .ready: if let list, list.span.isFinished { self.init(past: list, person) } else { self.init(today: list, person, places, roads, now) }
        }
    }

    private init(_ place: String, _ time: String = "") { (self.place, self.time) = (place, time) }

    private init(past list: DayList, _ person: Person) {
        guard let last = list.rows.first else { self.init(person.isYou ? "Nothing recorded" : "Nothing shared"); return }
        switch last.sort {
        case .visit, .journey: self.init(last.title, last.times == .allDay ? "all day" : "at midnight")
        case .missing: self.init("No location", "after \(list.clock(last.start))")
        }
    }

    @MainActor
    private init(today list: DayList?, _ person: Person, _ places: [SavedPlace], _ roads: RoadNames, _ now: Date) {
        func clock(_ date: Date) -> String { Words.recent(date, now: now, person.timeZone) }
        guard person.sharing != .paused else { self.init("Paused", person.pausedAt.map { "since \(clock($0))" } ?? ""); return }
        guard let position = person.position else { self.init("No location yet"); return }
        let near = places.first { $0.contains(position.point) }?.name ?? roads.near(position.point), last = list?.rows.first
        guard person.isLive(now: now) else { self.init(near, "last seen \(clock(position.seenAt))"); return }
        if let word = person.movement.now {
            self.init(word, last.flatMap { $0.movement == person.movement ? "for \(Words.duration(now.timeIntervalSince($0.start)))" : nil } ?? "")
        } else if let last, last.sort == .visit {
            self.init(near, last.times == .allDay ? "all day" : "since \(clock(last.start))")
        } else { self.init(near) }
    }
}
