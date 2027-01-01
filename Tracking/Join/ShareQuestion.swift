import Foundation

/// The one question after coming into a group: whether its people may see where you are.
/// Joining shares nothing, and neither does making a group, so this is the only place where it can begin.
struct ShareQuestion: Equatable, Sendable {
    enum Reason: Equatable, Sendable { case joined, made }

    let group: SharingGroup
    /// "You’re in Sample Family" or "Sample Family is ready"
    let title: String
    /// What is true as long as nobody has answered.
    let now: String
    /// What a yes opens.
    let offer: String
    let yes = "Share my location", no = "Not now"

    /// Nil when there is nothing to ask: they already share with this group, or have answered for it before.
    /// `sharesElsewhere` is whether another group sees them.
    init?(_ group: SharingGroup, after reason: Reason, isSharing: Bool, sharesElsewhere: Bool, asked: [String]) {
        guard !isSharing, !asked.contains(group.id.uuidString) else { return nil }
        self.group = group
        title = reason == .made ? "\(group.name) is ready" : "You’re in \(group.name)"
        now = sharesElsewhere ? "\(group.name) can’t see where you are yet." : "Nobody can see where you are yet."
        offer = Self.offer(isTrip: group.isTrip, days: group.historyDays, after: reason)
    }

    /// A family gets the last days and a trip gets all of it, unless someone has changed that.
    static func offer(isTrip: Bool, days: Int?, after reason: Reason = .joined) -> String {
        let past = switch days {
        case 0: ", but not your past days"
        case 1: " and your day so far"
        case nil: isTrip ? " and every day of the trip" : " and every day you share"
        case let days?: " and your last \(days) days"
        }
        // Whoever makes a group is alone in it at first.
        return "If you share, \(reason == .made ? "everyone who joins sees" : "they see") where you are\(past). Pause any time."
    }
}

/// Which groups have had their answer. Kept on this iPhone, for each account.
enum SharesAsked {
    private static func key(_ account: String) -> String { "sharesAsked.\(account)" }

    /// `account` is anything that stays the same for one person, like the id of their account.
    static func saved(for account: String, in defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: key(account)) ?? []
    }

    /// To be called with either answer, and not when the page only came up.
    static func add(_ group: SharingGroup.ID, for account: String, in defaults: UserDefaults = .standard) {
        let id = group.uuidString
        defaults.set(Array(([id] + saved(for: account, in: defaults).filter { $0 != id }).prefix(100)), forKey: key(account))
    }
}

extension ShareQuestion {
    /// The question for a group that someone just came into, from what their groups know right now.
    @MainActor
    init?(_ group: SharingGroup, after reason: Reason, people: any PeopleSource, account: String, defaults: UserDefaults = .standard) {
        let elsewhere = people.groups.contains { $0.id != group.id && people.isSharing(with: $0.id) }
        self.init(group, after: reason, isSharing: people.isSharing(with: group.id), sharesElsewhere: elsewhere,
                  asked: SharesAsked.saved(for: account, in: defaults))
    }
}
