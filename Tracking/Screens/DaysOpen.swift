import Foundation

/// Which of someone's days a group can open, and the one line that says why there are no more.
struct DaysOpen: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case open
        /// Before the days they share.
        case tooOld
        /// Before you were in the group, when nothing was shared with you.
        case beforeYou
        case ahead
    }

    /// Nobody keeps a day for longer, this iPhone and the server alike.
    static let longest = 90

    /// How many days are shared. 0 is none, nil is every one that is kept.
    let days: Int?
    /// The day you came into the group. Nil as long as the app isn't told.
    let joined: Date?
    /// Midnight of the newest day there is.
    let today: Date
    let calendar: Calendar
    private let isYou: Bool

    init(days: Int?, joined: Date? = nil, now: Date, calendar: Calendar, isYou: Bool = false) {
        self.days = days
        self.joined = joined.map(calendar.startOfDay)
        today = calendar.startOfDay(for: now)
        self.calendar = calendar
        self.isYou = isYou
    }

    /// Your own days are all here, whatever your groups can see of them.
    init(_ person: Person, joined: Date? = nil, now: Date) {
        self.init(days: person.isYou ? nil : person.showsDays ? person.historyDays : 0, joined: person.isYou ? nil : joined,
                  now: now, calendar: person.calendar, isYou: person.isYou)
    }

    /// Today can always be opened, because where someone is now doesn't depend on their past days.
    /// Without shared days, its page has to say that the rest of it is private.
    func state(_ day: Date) -> State {
        let day = calendar.startOfDay(for: day)
        if day > today { return .ahead }
        if day == today { return .open }
        guard SharedDays.isShared(day, days: min(days ?? Self.longest, Self.longest), today: today, calendar: calendar) else { return .tooOld }
        return joined.map { day < $0 } == true ? .beforeYou : .open
    }

    func isOpen(_ day: Date) -> Bool { state(day) == .open }

    /// The oldest day that can be opened.
    var first: Date {
        let oldest = calendar.date(byAdding: .day, value: 1 - max(1, min(days ?? Self.longest, Self.longest)), to: today) ?? today
        return min(today, max(oldest, joined ?? oldest))
    }

    /// The seven days under a day's page, the newest last. They move by whole weeks until `day` is among them.
    func week(showing day: Date) -> [Date] {
        let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: today).day ?? 0
        let back = max(0, ago) / 7 * 7
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - 6 - back, to: today) }
    }

    /// The day before or after one, if it can be opened.
    func day(_ steps: Int, from day: Date) -> Date? {
        calendar.date(byAdding: .day, value: steps, to: calendar.startOfDay(for: day)).flatMap { isOpen($0) ? $0 : nil }
    }

    /// "Nora shares 7 days with Sample Family." One sentence about the nearest reason, under the calendar.
    func line(_ name: String, group: String) -> String {
        if isYou { return "Your days stay on this iPhone for \(Self.longest) days." }
        if days == 0 { return DayHeader.closed(name, group: group) }
        if let joined, first == joined, joined < today || days != 1 {
            return "You joined \(joined == today ? "today" : "on \(Words.plainDay(joined, calendar.timeZone))"), so days start there."
        }
        guard let days, days < Self.longest else { return "\(name) shares every day with \(group). Days are kept for \(Self.longest) days." }
        return "\(name) shares \(SharedDays.title(days)) with \(group)."
    }
}

extension Words {
    /// "28 Dec"
    static func plainDay(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle().month(.abbreviated).day()
        style.timeZone = zone
        return date.formatted(style)
    }
}
