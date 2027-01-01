import Foundation

/// How many in a group share, as the list of groups says it.
struct GroupFacts: Equatable {
    /// You included.
    let people: Int
    /// Nil until the group's people have been on this iPhone once.
    var sharing: Int?
    let isPaused: Bool
    /// The time of the last answer, while there is no connection.
    var lastAnswer: String?

    /// `others` is everyone but you, or nil when nothing about them has arrived yet.
    init(memberCount: Int, others: [Person]?, youShare: Bool, lastAnswer: String? = nil) {
        // Someone can have joined since the list of groups was last read.
        people = max(memberCount, (others?.count ?? 0) + 1)
        // Whoever waits for a first place has sharing on.
        sharing = others.map { $0.count { $0.sharing != .paused } + (youShare ? 1 : 0) }
        isPaused = !youShare
        self.lastAnswer = lastAnswer
    }

    var line: String {
        if isPaused { return "You’re paused" }
        if people < 2 { return "Just you so far" }
        guard let sharing else { return "\(people) people" }
        let words = sharing == 1 ? "Only you’re sharing" : "\(sharing) of \(people) sharing"
        return lastAnswer.map { "\(words) at \($0)" } ?? words
    }

    /// For a screen reader, which has no faces to count.
    func spoken(_ name: String) -> String {
        let count = people < 2 || (sharing ?? 2) > 1 && !isPaused ? "" : ", \(people) people"
        return "\(name), \(line.prefix(1).lowercased() + line.dropFirst())\(count)"
    }
}

/// The groups you opened last come first.
enum GroupsOpened {
    private static let key = "groupsOpened"

    static func saved(in defaults: UserDefaults = .standard) -> [String] { defaults.stringArray(forKey: key) ?? [] }

    static func add(_ group: SharingGroup.ID, in defaults: UserDefaults = .standard) {
        let id = group.uuidString
        defaults.set(Array(([id] + saved(in: defaults).filter { $0 != id }).prefix(100)), forKey: key)
    }

    /// Groups that were never opened keep their order, after the others.
    static func sort(_ groups: [SharingGroup], opened: [String]) -> [SharingGroup] {
        let places = Dictionary(opened.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return groups.enumerated().sorted { a, b in
            (places[a.element.id.uuidString] ?? .max, a.offset) < (places[b.element.id.uuidString] ?? .max, b.offset)
        }.map(\.element)
    }
}

/// Who can see you, over all groups, as Settings says it.
struct Reach: Equatable {
    /// What iPhone lets Keepsake know.
    enum Access: Equatable { case always, whileOpen, off }

    /// One of your groups, and what it gets from you.
    struct Group: Equatable {
        let name: String
        let isSharing: Bool
        let historyDays: Int?
        /// Everyone but you. Nil until they have been on this iPhone once.
        let others: [Person.ID]?
        let memberCount: Int
    }

    enum Picture: Equatable { case faces, paused, needsAccess }

    let picture: Picture
    /// How many people can see you live.
    let count: Int
    let sentence: String
    var line: String?

    init(groups: [Group], access: Access) {
        let live = access == .off ? [] : groups.filter(\.isSharing)
        // Someone you share two groups with is still one person.
        let known = Set(live.flatMap { $0.others ?? [] })
        let unknown = live.filter { $0.others == nil }.map { max(0, $0.memberCount - 1) }.reduce(0, +)
        count = known.count + unknown
        let open = groups.filter { $0.historyDays != 0 && ($0.memberCount > 1 || !($0.others ?? []).isEmpty) }
        if count > 0 {
            picture = .faces
            sentence = count == 1 ? "1 person can see you" : "\(count) people can see you"
            return
        }
        picture = access == .off ? .needsAccess : .paused
        if live.isEmpty, !open.isEmpty {
            sentence = "Nobody can see you live"
            line = open.count > 1 ? "\(open.count) groups can still open your past days."
                : Self.past(open[0].name, days: open[0].historyDays)
        } else {
            sentence = "Nobody can see you"
            if groups.isEmpty { line = "You aren’t in a group yet." } else if !live.isEmpty { line = "Nobody else has joined yet." }
        }
    }

    /// "Sample Family can still open your last 7 days." Nil when it can't.
    static func past(_ group: String, days: Int?) -> String? {
        switch days {
        case 0: nil
        case 1: "\(group) can still open today."
        case nil: "\(group) can still open every day you’ve shared."
        case let days?: "\(group) can still open your last \(days) days."
        }
    }

    static func people(_ count: Int) -> String { "\(count) \(count == 1 ? "person" : "people")" }
}

/// How many of your days a group can open.
enum SharedDays {
    static let choices: [Int?] = [0, 1, 7, 30, nil]

    static func title(_ days: Int?) -> String {
        switch days {
        case nil: "All"
        case 0: "Off"
        case 1: "1 day"
        case let days?: "\(days) days"
        }
    }

    static func line(_ group: String, days: Int?) -> String {
        switch days {
        case 0: "\(group) can’t open any of your days. Sharing where you are now is separate."
        case nil: "\(group) can open every day you’ve shared."
        case 1: "\(group) can open the marked day."
        default: "\(group) can open the marked days."
        }
    }

    /// The five weeks that end with the one `today` is in, by the iPhone's own first weekday.
    static func weeks(today: Date, calendar: Calendar) -> [[Date]] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: today) else { return [] }
        return (0..<5).map { row in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: (row - 4) * 7 + $0, to: week.start) }
        }
    }

    static func isShared(_ day: Date, days: Int?, today: Date, calendar: Calendar) -> Bool {
        let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: today)).day ?? 0
        return ago >= 0 && ago < (days ?? .max)
    }

    /// "December", or "November to December". The last days of the month before only fill the first week, as in everyone's calendar.
    static func title(today: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle(locale: calendar.locale ?? .current).month(.wide)
        style.timeZone = calendar.timeZone
        let first = (weeks(today: today, calendar: calendar).first?.last ?? today).formatted(style), last = today.formatted(style)
        return first == last ? last : "\(first) to \(last)"
    }
}
