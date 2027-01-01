import Foundation

/// One day of someone's life, by their own clock, and how much of it has passed.
struct DaySpan: Equatable, Sendable {
    /// Their midnight.
    let start: Date
    /// The next one, which is not always 24 hours later.
    let end: Date
    let now: Date
    let calendar: Calendar

    init(_ day: Date, now: Date, calendar: Calendar) {
        let start = calendar.startOfDay(for: day)
        self.start = start
        end = calendar.date(byAdding: .day, value: 1, to: start).map(calendar.startOfDay) ?? start.addingTimeInterval(86400)
        self.now = now
        self.calendar = calendar
    }

    var zone: TimeZone { calendar.timeZone }
    /// It ran to 24:00, so nothing in it is going on anymore.
    var isFinished: Bool { now >= end }
    /// The newest minute there can be something to say about.
    var limit: Date { min(end, max(start, now)) }
}

/// What a list and a header write about a place.
struct PlaceWords: Equatable, Sendable {
    /// "Home", or the street and the number, or "Near Old Church Street".
    let title: String
    /// The postcode and the town, where the title is an address.
    var second: String?
    /// Short enough to write under the ground.
    var area: String?

    static let unsaved = PlaceWords(title: "Unsaved place")

    /// In a list "Near" would stand in front of nearly every name.
    var name: String { title.hasPrefix("Near ") ? String(title.dropFirst(5)) : title }
}

/// Someone's day as a list: visits, journeys and missing time, newest first.
/// Made once from a day that was read, without any view.
struct DayList: Equatable, Sendable {
    enum Sort: Hashable, Sendable { case visit, journey, missing }

    /// What is known about the two ends of a row.
    enum Times: Hashable, Sendable {
        /// Both ends were seen.
        case between
        /// It was already so at midnight.
        case until
        /// Nobody has seen it end. That covers what goes on right now, the last news, and the evening of a finished day.
        case since
        case allDay
    }

    struct Row: Equatable, Identifiable, Sendable {
        /// Stays the same while a row grows, so a list can move its rows instead of replacing them.
        struct ID: Hashable, Sendable {
            let sort: Sort
            let start: Date
            /// Counts up in the rare case that the name is already taken.
            var copy = 0
        }

        let id: ID
        /// Its place in the day from the morning on, which is also its leg of the line and of the ground.
        let leg: Int
        let sort: Sort
        let start: Date
        let end: Date
        let times: Times
        /// Still going on as far as anybody knows.
        let isCurrent: Bool
        /// Nil except for a journey.
        var movement: Movement?
        var meters: Double?
        /// What to draw on the map. Empty for missing time, and one line never crosses a silence.
        var lines: [[DayJournal.Point]] = []
        /// Nil except for a visit.
        var point: DayJournal.Point?
        var place: PlaceWords?

        // The words, ready to draw.
        let title: String
        /// "9:29 to 9:41", "Since 16:10", "Until 7:40" or "All day"
        let time: String
        /// When it began. Nil when it was already so at midnight.
        var clock: String?
        /// "42 min"
        let length: String
        /// "0.9 km"
        var distance: String?
        /// Everything above as someone would say it.
        let spoken: String

        var duration: TimeInterval { end.timeIntervalSince(start) }
        var way: DayLine.Way { movement.map(DayLine.Way.init) ?? (sort == .visit ? .still : .unknown) }
    }

    /// Shorter silences are not rows. Five minutes is also the shortest visit, so nothing in a list is shorter unless it is
    /// a journey, and everything below it is the recording starting over and not someone's time.
    static let shortestMissing = DayJournal.minimumGap

    let span: DaySpan
    let ending: DayLine.Ending
    /// Newest first.
    private(set) var rows: [Row] = []
    /// The same day from the morning on, without the silences that are too short and up to where it is known.
    private(set) var journal = DayJournal.empty
    /// One leg for each row, in the order of the day.
    private(set) var line = DayLine(legs: [])

    /// `places` gives the words for a place. `previous` is the same day as it was shown before, whose rows keep their ids.
    init(_ journal: DayJournal, on span: DaySpan, ending: DayLine.Ending = .now, after previous: DayList? = nil,
         places: (DayJournal.Point) -> PlaceWords? = { _ in nil }) {
        self.span = span
        // Whatever someone does today says nothing about a day that is over.
        self.ending = span.isFinished ? .now : ending
        let entries = Self.entries(journal.entries, until: limit, isFinished: span.isFinished, isLive: self.ending == .now, from: span.start)
        // A day without a single place is a day without news.
        guard entries.contains(where: { if case .gap = $0.kind { false } else { true } }) else { return }
        self.journal = DayJournal(entries: entries, lastSample: journal.lastSample)
        line = Self.line(self.journal)
        let ids = Self.ids(entries, after: previous?.span.start == span.start ? previous : nil)
        rows = entries.indices.reversed().map { row($0, id: ids[$0], places: places) }
    }

    /// The last minute anything is known about.
    var limit: Date {
        switch ending {
        case .now: span.limit
        case .lastSeen(let date), .paused(let date): max(span.start, min(date, span.limit))
        }
    }

    /// Today, and heard from just now.
    var isLive: Bool { !span.isFinished && ending == .now && !journal.entries.isEmpty }
    var isEmpty: Bool { rows.isEmpty }
    /// Nobody was seen going anywhere.
    var isQuiet: Bool { !rows.isEmpty && !rows.contains { $0.sort == .journey } }

    // MARK: Finding a row

    func row(leg: Int) -> Row? { rows.indices.contains(rows.count - 1 - leg) ? rows[rows.count - 1 - leg] : nil }
    func row(_ id: Row.ID) -> Row? { rows.first { $0.id == id } }

    /// What someone did at a minute. A moment nobody has a row for belongs to the one before it.
    func row(at date: Date) -> Row? { rows.first { $0.start <= date } ?? rows.last }

    /// What came right before and right after.
    func earlier(than id: Row.ID) -> Row? { row(id).flatMap { row(leg: $0.leg - 1) } }
    func later(than id: Row.ID) -> Row? { row(id).flatMap { row(leg: $0.leg + 1) } }

    // MARK: Putting the day in order

    private typealias Entry = DayJournal.Entry

    private static func entries(_ all: [Entry], until limit: Date, isFinished: Bool, isLive: Bool, from start: Date) -> [Entry] {
        var entries: [Entry] = []
        /// Nothing but a silence too short to show lies between the last entry and the next.
        var isInterrupted = false
        let known = merged(all.filter { $0.start < limit && ($0.end > start || $0.start >= start) })
        for entry in known {
            if case .gap = entry.kind, entry.duration < shortestMissing {
                isInterrupted = true
                continue
            }
            if isInterrupted, let last = entries.last, let one = joined(last, entry) { entries[entries.count - 1] = one } else { entries.append(entry) }
            isInterrupted = false
        }
        guard let last = entries.last else { return [] }

        // Nobody saw the last one end, so it goes on for as long as the day is known. A journey doesn't go on by itself.
        var end = max(last.end, limit), isArriving = false
        if case .journey = last.kind, !isLive || isFinished {
            isArriving = isFinished && limit.timeIntervalSince(last.end) >= shortestMissing
            end = last.end
        }
        entries[entries.count - 1] = Entry(id: last.id, start: last.start, end: end, kind: last.kind)
        if isArriving { entries.append(Entry(id: 0, start: last.end, end: limit, kind: .gap(.noUpdates))) }

        var number = 0
        return entries.enumerated().map { index, entry in
            var kind = entry.kind
            if case .stop(let stop) = kind {
                number += 1
                kind = .stop(.init(number: number, point: stop.point, isLast: index == entries.count - 1))
            }
            return Entry(id: index, start: max(start, entry.start), end: min(limit, max(entry.start, entry.end)), kind: kind)
        }
    }

    /// Silences that follow each other are one.
    private static func merged(_ entries: [Entry]) -> [Entry] {
        entries.reduce(into: []) { merged, entry in
            if case .gap(let reason) = entry.kind, let last = merged.last, case .gap(let earlier) = last.kind {
                merged[merged.count - 1] = Entry(id: last.id, start: last.start, end: max(last.end, entry.end), kind: .gap(reason == earlier ? reason : .noUpdates))
            } else {
                merged.append(entry)
            }
        }
    }

    /// The same visit or the same journey, on both sides of a silence too short to show.
    private static func joined(_ a: Entry, _ b: Entry) -> Entry? {
        switch (a.kind, b.kind) {
        case (.stop(let here), .stop(let there)) where here.point.meters(to: there.point) <= DayJournal.stopRadius:
            Entry(id: a.id, start: a.start, end: b.end, kind: a.duration >= b.duration ? a.kind : b.kind)
        case (.journey(let first), .journey(let second)) where first.movement == second.movement:
            Entry(id: a.id, start: a.start, end: b.end, kind: .journey(.init(
                movement: first.movement, meters: first.meters + second.meters, lines: first.lines + second.lines)))
        default: nil
        }
    }

    /// The day's line, where a journey after missing time begins at its own first point and not where the last news came from.
    private static func line(_ journal: DayJournal) -> DayLine {
        let line = DayLine(journal), entries = journal.entries
        let origin = entries.lazy.compactMap { entry -> DayJournal.Point? in
            switch entry.kind {
            case .stop(let stop): stop.point
            case .journey(let journey): journey.lines.first?.first
            case .gap: nil
            }
        }.first
        guard let origin, line.legs.count == entries.count else { return line }
        return DayLine(legs: line.legs.enumerated().map { index, leg in
            guard index > 0, case .gap = entries[index - 1].kind, case .journey(let journey) = entries[index].kind,
                  let first = journey.lines.first?.first else { return leg }
            return .init(way: leg.way, start: leg.start, end: leg.end, meters: [first.meters(to: origin)] + leg.meters.dropFirst(), place: nil)
        })
    }

    // MARK: Ids

    private static func sort(_ entry: Entry) -> Sort {
        switch entry.kind {
        case .stop: .visit
        case .journey: .journey
        case .gap: .missing
        }
    }

    /// A start can move by a minute when more is known. Whoever covers most of an old row is that row.
    private static func ids(_ entries: [Entry], after previous: DayList?) -> [Row.ID] {
        var ids: [Int: Row.ID] = [:], used: Set<Row.ID> = []
        var pairs: [(seconds: TimeInterval, index: Int, id: Row.ID)] = []
        for (index, entry) in entries.enumerated() {
            for row in previous?.rows ?? [] where row.sort == sort(entry) {
                let seconds = min(row.end, entry.end).timeIntervalSince(max(row.start, entry.start))
                if seconds > 0 { pairs.append((seconds, index, row.id)) }
            }
        }
        for pair in pairs.sorted(by: { ($1.seconds, $0.index) < ($0.seconds, $1.index) }) where ids[pair.index] == nil && !used.contains(pair.id) {
            ids[pair.index] = pair.id
            used.insert(pair.id)
        }
        return entries.enumerated().map { index, entry in
            if let id = ids[index] { return id }
            var id = Row.ID(sort: sort(entry), start: entry.start)
            while !used.insert(id).inserted { id.copy += 1 }
            return id
        }
    }

    // MARK: Words

    private func row(_ leg: Int, id: Row.ID, places: (DayJournal.Point) -> PlaceWords?) -> Row {
        let entry = journal.entries[leg], isLast = leg == journal.entries.count - 1
        // The first points of a day come in a moment after midnight.
        let isEarly = leg == 0 && entry.start.timeIntervalSince(span.start) < 60
        let isOpen: Bool = if case .journey = entry.kind { isLast && isLive } else { isLast }
        let times: Times = isEarly ? (isOpen ? .allDay : .until) : isOpen ? .since : .between
        let time = words(times, entry, isLast: isLast), length = Words.duration(entry.duration)
        let long = Words.spoken(entry.duration)
        func make(_ title: String, _ movement: Movement? = nil, _ meters: Double? = nil, _ lines: [[DayJournal.Point]] = [],
                  _ point: DayJournal.Point? = nil, _ place: PlaceWords? = nil) -> Row {
            let trip = meters.flatMap { $0 > 0 ? $0 : nil }
            let what = movement == nil ? (point == nil ? title.lowercased() : place?.name ?? title) : title.lowercased()
            return Row(id: id, leg: leg, sort: Self.sort(entry), start: entry.start, end: entry.end, times: times, isCurrent: isLast && isLive,
                       movement: movement, meters: meters, lines: lines, point: point, place: place, title: title, time: time,
                       clock: isEarly ? nil : clock(entry.start), length: length, distance: trip.map(Words.trip),
                       spoken: ([spoken(times, entry, isCurrent: isLast && isLive), what, long] + (trip.map { [Words.spokenTrip($0)] } ?? [])).joined(separator: ", "))
        }
        switch entry.kind {
        case .stop(let stop):
            let place = places(stop.point) ?? .unsaved
            return make(place.title, nil, nil, [], stop.point, place)
        case .journey(let journey):
            return make(journey.movement.now ?? "On the way", journey.movement, journey.meters, journey.lines)
        case .gap:
            // Never why. Nobody here can tell a flat battery from a choice.
            return make("No location")
        }
    }

    /// "9:41", by the clock of the one whose day it is.
    func clock(_ date: Date) -> String {
        span.isFinished ? Words.time(date, span.zone) : Words.recent(date, now: span.now, span.zone)
    }

    private func spoken(_ times: Times, _ entry: Entry, isCurrent: Bool) -> String {
        switch times {
        case .between: "\(clock(entry.start)) to \(clock(entry.end))"
        case .until: "until \(clock(entry.end))"
        case .since: isCurrent ? "\(clock(entry.start)) until now" : span.isFinished ? "\(clock(entry.start)) to midnight" : "since \(clock(entry.start))"
        case .allDay: "all day"
        }
    }

    private func words(_ times: Times, _ entry: Entry, isLast: Bool) -> String {
        var last: String?
        if isLast, case .stop = entry.kind {
            switch ending {
            case .now: break
            case .lastSeen: last = "last seen \(clock(entry.end))"
            case .paused: last = "paused \(clock(entry.end))"
            }
        }
        switch times {
        case .between: return "\(clock(entry.start)) to \(clock(entry.end))"
        case .until: return "Until \(clock(entry.end))"
        case .since: return "Since \(clock(entry.start))" + (last.map { ", \($0)" } ?? "")
        // All day is only true until the last news.
        case .allDay: return last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "All day"
        }
    }
}

extension Words {
    /// "0.9 kilometers"
    static func spokenTrip(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .wide, usage: .road))
    }
}

extension RoadNames {
    /// What to write about a place: your own name for it, then its address, then only what is near.
    func words(_ point: DayJournal.Point, places: [SavedPlace]) -> PlaceWords {
        let address = address(near: point)
        if let name = places.first(where: { $0.contains(point) })?.name { return PlaceWords(title: name, area: name) }
        // A single line is a street at best, and not a house anybody was seen in.
        if let address, let second = address.second { return PlaceWords(title: address.title, second: second, area: address.area) }
        return PlaceWords(title: near(point), area: address?.area)
    }
}

extension Activities {
    /// The list of a day that was read, with the words for its places. Nil until `load` has brought it.
    /// Streets come in later, and then this makes the same rows with better words.
    func list(_ person: Person, in group: SharingGroup.ID, on date: Date, after previous: DayList? = nil) -> DayList? {
        guard let read = journal(person, in: group, on: date) else { return nil }
        let places = people.places(in: group), names = roads
        return DayList(read, on: DaySpan(date, now: now, calendar: person.calendar), ending: person.ending(line(person, in: group, on: date), now: now), after: previous) {
            names.words($0, places: places)
        }
    }
}
