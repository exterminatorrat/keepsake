import Foundation

/// What the header of a day says: about the whole day, or about the one leg that is chosen.
struct DayHeader: Equatable, Sendable {
    /// "Today" or "Wed 30 Dec", and with a leg chosen "9:50 to 10:08". It stands beside the name.
    let day: String
    /// "13 km", for the whole day only.
    var distance: String?
    /// The place, where someone was going, or what is known about the day.
    var title = ""
    /// The postcode and the town of an address.
    var second: String?
    /// Since when, for how long and how far.
    var state = ""
    /// What the state says is so right now.
    var isLive = false
    /// What the state says may be different by now.
    var isOld = false
    /// The header as someone would say it, without the name.
    let spoken: String

    /// Today, in the words of the person's own panel. `offline` is when this iPhone last heard anything, while it can't ask.
    init(_ list: DayList, words: PersonWords, offline: String? = nil) {
        let meters = list.journal.meters, isOffline = offline != nil && !words.isLive
        day = "Today"
        distance = Self.total(meters)
        title = words.title
        second = words.second
        state = isOffline ? offline.map { "Offline, last update \($0)" } ?? "" : words.state
        isLive = words.isLive
        isOld = words.isOld
        let said = isOffline ? state.lowercased() : words.spoken
        spoken = Self.sentences(["today", [title, second, said].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "), Self.spokenTotal(meters)])
    }

    /// A day that is over. `zone` names the place whose clock the hours go by, where that isn't yours.
    init(past list: DayList, zone: String? = nil) {
        let meters = list.journal.meters, last = list.rows.first, seen = list.rows.first { $0.sort == .visit }
        day = Words.shortDay(list.span.start, list.span.zone)
        distance = Self.total(meters)
        if let last, last.sort == .visit {
            title = last.title
            second = last.place?.second
            state = last.times == .allDay ? "Here all day" : "From \(list.clock(last.start)) to midnight"
        } else if let last {
            // They were still on their way, or nobody knows.
            title = last.sort == .journey ? last.title : seen?.title ?? last.title
            state = last.sort == .journey ? "From \(list.clock(last.start))" : "No location after \(list.clock(last.start))"
        }
        if let zone { state += ", \(zone) time" }
        spoken = Self.sentences([Words.longDay(list.span.start, list.span.zone), [title, second, state.lowercased()].compactMap { $0 }.joined(separator: ", "), Self.spokenTotal(meters)])
    }

    /// One visit, one journey or missing time.
    init(_ row: DayList.Row, in list: DayList) {
        let from = list.clock(row.start), to = list.clock(row.end)
        day = switch row.times {
        case .between: "\(from) to \(to)"
        case .until: "until \(to)"
        case .since: list.span.isFinished ? "\(from) to midnight" : "since \(from)"
        case .allDay: "all day"
        }
        switch row.sort {
        case .visit:
            title = row.title
            // How exactly the place is known is in its title, which says "Near" where it is only an address.
            state = row.length
        case .journey:
            let there = list.row(leg: row.leg + 1)?.place?.name, here = list.row(leg: row.leg - 1)?.place?.name
            title = there.map { "\(row.title) to \($0)" } ?? row.title
            state = ([row.length, row.distance] + [here.map { "from \($0)" }]).compactMap { $0 }.joined(separator: ", ")
        case .missing:
            title = row.title
            state = row.length
        }
        let trip = row.meters.flatMap { $0 > 0 ? Words.spokenTrip($0) : nil }
        spoken = [title, day, Words.spoken(row.duration), trip].compactMap { $0 }.joined(separator: ", ")
    }

    /// A day without a single place, or one that can't be shown. It never says why.
    init(_ span: DaySpan, _ words: (title: String, line: String)) {
        day = Self.day(span)
        title = words.title
        state = words.line
        spoken = Self.sentences([span.isFinished ? Words.longDay(span.start, span.zone) : "today", title, state])
    }

    /// Someone whose past days are closed. There is no day to name. `isOnMap` is whether you still see where they are.
    init(closed name: String, isOnMap: Bool) {
        day = ""
        title = "\(name)’s past days are private"
        state = isOnMap ? "You can still see where they are now." : ""
        spoken = Self.sentences([title, state])
    }

    /// "Today" or "Wed 30 Dec", which is right before anything is known about the day.
    static func day(_ span: DaySpan) -> String { span.isFinished ? Words.shortDay(span.start, span.zone) : "Today" }

    private static func total(_ meters: Double) -> String? { meters > 0 ? Words.trip(meters) : nil }
    private static func spokenTotal(_ meters: Double) -> String? { meters > 0 ? Words.spokenTrip(meters) : nil }
    private static func sentences(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ") }

    /// A day without a single place. It never says why, and says it once. `name` is nil for your own.
    static func empty(_ span: DaySpan, name: String?) -> (title: String, line: String) {
        guard span.isFinished else { return ("Nothing yet today", "") }
        let day = Words.weekday(span.start, now: span.now, span.calendar)
        return (name == nil ? "Nothing was recorded on \(day)" : "Nothing was shared on \(day)", "")
    }

    /// A day that couldn't be read. Without a connection nobody has to do anything about it.
    static func failed(_ span: DaySpan, isOffline: Bool) -> (title: String, line: String) {
        let day = span.isFinished ? Words.weekday(span.start, now: span.now, span.calendar) : "Today"
        return isOffline ? ("\(day) isn’t on this iPhone yet", "It loads by itself when you’re online again.") : ("\(day) couldn’t be loaded", "")
    }

    /// For someone whose past days are closed to this group.
    static func closed(_ name: String, group: String) -> String { "\(name) keeps past days private in \(group)." }
}

/// How long and how far someone went in one way, under the ground of their day.
struct DayTotal: Equatable, Sendable, Identifiable {
    let way: DayLine.Way
    /// Nobody knows where they were.
    var isMissing = false
    /// "42 min"
    let value: String
    /// "Walking"
    let title: String
    /// "3.4 km"
    var distance: String?
    let spoken: String
    var id: String { title }

    var words: String { [title, distance].compactMap { $0 }.joined(separator: ", ") }

    /// At most three, the longest time first and missing time last.
    static func all(_ journal: DayJournal) -> [DayTotal] {
        let summary = DaySummary(journal)
        let ways = summary.totals.sorted { $0.seconds > $1.seconds }.map { total in
            let title = total.movement.now ?? "On the way", trip = total.meters > 0 ? total.meters : nil
            return DayTotal(way: DayLine.Way(total.movement), value: Words.duration(total.seconds), title: title, distance: trip.map(Words.trip),
                            spoken: [title, Words.spoken(total.seconds), trip.map(Words.spokenTrip)].compactMap { $0 }.joined(separator: ", "))
        }
        let missing = summary.missing > 0 ? [DayTotal(way: .still, isMissing: true, value: Words.duration(summary.missing), title: "No location", spoken: "No location, \(Words.spoken(summary.missing))")] : []
        return Array((ways + missing).prefix(3))
    }
}

extension Words {
    /// "Sunday" within the last week, and "Sun 3 Jan" before that.
    static func weekday(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        guard (0..<7).contains(days(from: date, to: now, calendar)) else { return shortDay(date, calendar.timeZone) }
        var style = Date.FormatStyle().weekday(.wide)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    /// "Sun 3 Jan", without the year, which nobody has to be told within three months.
    static func shortDay(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
        style.timeZone = zone
        return date.formatted(style).replacing(",", with: "")
    }

    /// "Wednesday 30 December"
    static func longDay(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle().weekday(.wide).month(.wide).day()
        style.timeZone = zone
        return date.formatted(style)
    }

    /// "Frankfurt", from "Frankfurt am Main". The clock of a town goes by its short name.
    static func clock(of town: String) -> String {
        let words = town.split(separator: " ").prefix { $0.first?.isLowercase != true }
        return words.isEmpty ? town : words.joined(separator: " ")
    }

    private static func days(from date: Date, to now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? .max
    }
}
