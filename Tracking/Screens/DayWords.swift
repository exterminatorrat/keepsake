import Foundation

/// What the header of a day says: about the whole day, or about the one leg that is chosen.
struct DayHeader: Equatable, Sendable {
    /// How far someone went in one way of moving.
    struct Distance: Equatable, Sendable, Identifiable {
        let movement: Movement
        /// "Cycling", or "On the way" when nobody knows how.
        let title: String
        /// "10.6 km"
        let text: String
        let spoken: String
        var id: Movement { movement }
    }

    /// "Today", "Yesterday" or "Wed 30 Dec"
    let day: String
    /// The place, the way of moving, or what is known about the day. Nil where the person's own words say more, as for today.
    var title: String?
    var second: String?
    /// "9:29 to 9:41" or "All day"
    var time: String?
    /// "12 min"
    var length: String?
    /// "0.9 km"
    var distance: String?
    /// At most two, the longest first.
    var distances: [Distance] = []
    let spoken: String

    /// The whole day. `name` is nil for your own.
    init(_ list: DayList, name: String?) {
        let span = list.span, day = Words.date(span.start, now: span.now, span.calendar)
        guard !list.isEmpty else {
            let empty = Self.empty(span, name: name)
            self.init(day: day, title: empty.title, second: empty.line, spoken: "\(empty.title). \(empty.line)")
            return
        }
        let distances = Self.distances(list.journal), last = list.rows.first { $0.sort == .visit }
        var title: String?, second: String?, time: String?
        if list.isQuiet {
            // One place the whole day long. With a hole in it nobody can say so.
            title = list.rows.count == 1 ? last?.title : nil
            second = list.rows.count == 1 ? last?.place?.second : nil
            let missing = list.rows.filter { $0.sort == .missing }.reduce(0) { $0 + $1.duration }
            time = list.rows.count == 1 ? last?.time : missing > 0 ? "No location for \(Words.duration(missing))" : "No journeys"
        } else if span.isFinished, list.rows.first?.sort == .visit {
            title = last?.title
            second = last?.place?.second
        }
        self.init(day: day, title: title, second: second, time: time, distances: distances,
                  spoken: ([day, title, time].compactMap { $0 } + distances.map { "\($0.title), \($0.spoken)" }).joined(separator: ", "))
    }

    /// One visit, one journey or missing time.
    init(_ row: DayList.Row, in list: DayList) {
        let span = list.span, day = Words.date(span.start, now: span.now, span.calendar)
        let second = row.sort == .journey ? Self.way(list.row(leg: row.leg - 1), list.row(leg: row.leg + 1)) : row.place?.second
        self.init(day: day, title: row.title, second: second, time: row.time, length: row.length, distance: row.distance,
                  spoken: [row.spoken, row.sort == .journey ? second : nil].compactMap { $0 }.joined(separator: ", "))
    }

    private init(day: String, title: String? = nil, second: String? = nil, time: String? = nil, length: String? = nil, distance: String? = nil,
                 distances: [Distance] = [], spoken: String) {
        self.day = day
        self.title = title
        self.second = second
        self.time = time
        self.length = length
        self.distance = distance
        self.distances = distances
        self.spoken = spoken
    }

    /// "10.6 km, 1.2 km" needs no total: the two ways of moving that went farthest.
    static func distances(_ journal: DayJournal) -> [Distance] {
        DaySummary(journal).totals.filter { $0.meters > 0 }.prefix(2).map {
            Distance(movement: $0.movement, title: $0.movement.now ?? "On the way", text: Words.trip($0.meters), spoken: Words.spokenTrip($0.meters))
        }
    }

    /// "From Home to Fulham Road", with only the ends where someone was seen.
    private static func way(_ before: DayList.Row?, _ after: DayList.Row?) -> String? {
        let from = before?.sort == .visit ? before?.title : nil, to = after?.sort == .visit ? after?.title : nil
        switch (from, to) {
        case let (from?, to?): return "From \(from) to \(to)"
        case let (from?, nil): return "From \(from)"
        case let (nil, to?): return "To \(to)"
        case (nil, nil): return nil
        }
    }

    /// A day without a single place. It never says why.
    static func empty(_ span: DaySpan, name: String?) -> (title: String, line: String) {
        guard span.isFinished else {
            return ("Nothing yet today", name.map { "There is no location from \($0) today." } ?? "There is no location from this iPhone today.")
        }
        let day = Words.weekday(span.start, now: span.now, span.calendar)
        guard let name else { return ("Nothing was recorded on \(day)", "There is no location from this iPhone for this day.") }
        return ("Nothing was shared on \(day)", "There is no location from \(name) for this day.")
    }

    /// For someone whose past days are closed to this group.
    static func closed(_ name: String, group: String) -> String { "\(name) keeps past days private in \(group)." }
}

extension Words {
    /// "Today", "Yesterday", and then "Wed 30 Dec" in the iPhone's own order.
    static func date(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        switch days(from: date, to: now, calendar) {
        case 0: "Today"
        case 1: "Yesterday"
        default: shortDay(date, calendar.timeZone)
        }
    }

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
        return date.formatted(style)
    }

    private static func days(from date: Date, to now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? .max
    }
}
