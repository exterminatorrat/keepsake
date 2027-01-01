import Foundation

/// More made-up groups for pictures of settings and of the list of groups.
struct SampleGroups {
    private(set) var groups: [SharingGroup]
    private(set) var people: [SharingGroup.ID: [Person]] = [:]
    /// Groups that don't see you right now.
    private(set) var hidden: Set<SharingGroup.ID> = []
    /// Nobody but the family has been on this iPhone yet.
    var isLoading = false
    var account = YourAccount(email: "hannah@example.com", name: "Hannah")

    /// `look` is a color, and someone with a small letter has paused.
    private typealias Cast = [(name: String, look: Int)]

    private static func id(_ index: Int) -> SharingGroup.ID { UUID(uuidString: "00000000-0000-4000-9000-0000000000\(10 + index)")! }

    private init(family: SharingGroup) { groups = [family] }

    private mutating func add(_ name: String, _ count: Int, _ cast: Cast, paused: Bool = false, days: Int? = 7, isTrip: Bool = false, owner: Int? = nil) {
        let index = groups.count, id = Self.id(index)
        var all = cast
        // The ones that are only a number in a list.
        while all.count < count - 1 { all.append(("P\(all.count)", all.count % PersonColor.all.count)) }
        people[id] = all.enumerated().map { place, one in
            let isPaused = one.name.first?.isLowercase == true
            var person = Person(id: UUID(uuidString: String(format: "00000000-0000-4000-a000-%06d%06d", index, place))!, name: one.name.capitalized,
                                sharing: isPaused ? .paused : .on, look: one.look)
            person.isOwner = place == owner
            return person
        }
        groups.append(SharingGroup(id: id, name: name, memberCount: count, isTrip: isTrip, historyDays: days))
        if paused { hidden.insert(id) }
    }

    private static func family(days: Int? = 7) -> SharingGroup {
        SharingGroup(id: id(0), name: "Sample Family", memberCount: 6, isOwner: true, historyDays: days)
    }

    /// One group you started, and one that someone else did and that you paused.
    static func settings(days: Int? = 7, paused: Bool = false) -> SampleGroups {
        var all = SampleGroups(family: family(days: days))
        all.add("Close Friends", 3, [("Vera", 2), ("Ines", 4)], paused: true, days: 0, owner: 0)
        if paused { all.hidden.insert(id(0)) }
        return all
    }

    static var list: SampleGroups {
        var all = SampleGroups(family: family())
        all.add("School", 4, [("Tom", 2), ("Mia", 4), ("jan", 3)])
        all.add("Close Friends", 3, [("Vera", 2), ("Ines", 4)], paused: true, days: 0, owner: 0)
        all.add("Basketball", 6, [("dan", 0), ("paul", 4), ("eli", 1), ("max", 2), ("kim", 3)])
        all.add("London Trip", 4, [("Nora", 0), ("Vera", 2), ("Sam", 1)], isTrip: true)
        return all
    }

    /// Before the first one. `name` is empty for someone who was never asked for it.
    static func none(name: String = "Hannah") -> SampleGroups {
        var all = SampleGroups(family: family())
        all.groups = []
        all.account = YourAccount(email: "hannah@example.com", name: name)
        return all
    }

    /// One that was just made or joined, which doesn't see you yet.
    static func fresh(_ name: String, isTrip: Bool = false, isOwner: Bool) -> SampleGroups {
        var all = none()
        if isOwner { all.make(name, isTrip: isTrip) } else { all.comeIn(name) }
        all.hidden = Set(all.groups.map(\.id))
        return all
    }

    /// A new one with nobody else in it.
    @discardableResult mutating func make(_ name: String, isTrip: Bool) -> SharingGroup.ID {
        let id = Self.id(40 + groups.count)
        groups.insert(SharingGroup(id: id, name: name, memberCount: 1, isTrip: isTrip, isOwner: true, historyDays: isTrip ? nil : 7), at: 0)
        people[id] = []
        return id
    }

    /// The family, whose people are on the map.
    @discardableResult mutating func comeIn(_ name: String = "Sample Family") -> SharingGroup.ID {
        let id = Self.id(0)
        groups.insert(SharingGroup(id: id, name: name, memberCount: 6, historyDays: 7), at: 0)
        return id
    }

    static var one: SampleGroups { SampleGroups(family: family()) }

    /// Long names, and more of them than fit.
    static var many: SampleGroups {
        var all = SampleGroups(family: family())
        all.add("School", 4, [("Tom", 2), ("Mia", 4), ("jan", 3)])
        all.add("Close Friends", 3, [("Vera", 2), ("Ines", 4)], paused: true, days: 0, owner: 0)
        all.add("Großeltern, Tanten und Cousins in Baden-Württemberg", 12, [("Greta", 5), ("Theo", 0), ("ada", 1), ("bo", 2), ("cy", 3)])
        all.add("Basketball", 6, [("dan", 0), ("paul", 4), ("eli", 1), ("max", 2), ("kim", 3)])
        all.add("London Trip", 4, [("Nora", 0), ("Vera", 2), ("Sam", 1)], isTrip: true)
        all.add("Hockey parents, Thursday evening", 9, [("Ben", 3), ("Eva", 1), ("ada", 1), ("bo", 2), ("cy", 3), ("di", 4)])
        all.add("Running club", 5, [("Cleo", 5), ("rita", 2), ("ada", 1), ("bo", 2)])
        all.add("Ski week", 6, [("Finn", 1), ("Milo", 0)])
        return all
    }

    /// Everything as long as it gets.
    static var long: SampleGroups {
        var all = SampleGroups(family: SharingGroup(id: id(0), name: "The Mozart-Straße Neighbours and Cousins", memberCount: 15, isOwner: true, historyDays: 30))
        all.add("Summer in Saint-Catherine Street West", 4, [("Ada", 1), ("Ben", 3), ("Cleo", 5)], paused: true)
        all.account = YourAccount(email: "hannah.maria.vonhohenstein@example.com", name: "Hannah-Maria von Hohenstein")
        return all
    }

    mutating func share(days: Int?, with group: SharingGroup.ID) {
        guard let index = groups.firstIndex(where: { $0.id == group }) else { return }
        groups[index].historyDays = days
    }
}
