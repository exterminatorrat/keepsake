import Foundation
import Observation

/// The made-up family's last week of 2026, for pictures and tests of whole days. It is Thursday, December 31, 17:24 in London.
@Observable @MainActor
final class SampleDays: PeopleSource {
    typealias Point = DayJournal.Point
    typealias Leg = SampleDay.Leg

    enum Kind {
        case usual
        /// Nothing came in after 15:20.
        case offline
        /// Yesterday never comes.
        case slow
        /// Leon is still in Frankfurt.
        case away
    }

    static let evening = Date(timeIntervalSince1970: 1_798_737_840)

    let now: Date? = SampleDays.evening
    let sync: SyncStatus
    let groups = [SharingGroup(id: UUID(uuidString: "00000000-0000-4000-9000-000000000000")!, name: "Sample Family", memberCount: 6, isOwner: true)]
    let yourBattery: Int? = 76
    let account: YourAccount? = YourAccount(email: "hana@example.com", name: "Hana")
    private let kind: Kind
    private var members: [Person] = []
    private var shares = true

    init(_ kind: Kind = .usual) {
        self.kind = kind
        sync = kind == .offline ? .offline(waiting: 12) : .localOnly
        let all: [(UUID, String, Int)] = [(SampleFamily.nora, "Nora", 68), (SampleFamily.vera, "Vera", 54), (SampleFamily.leon, "Leon", 41), (SampleFamily.otto, "Otto", 37), (SampleFamily.ines, "Ines", 50)]
        let looks = [SampleFamily.nora: 0, SampleFamily.leon: 1, SampleFamily.vera: 2, SampleFamily.otto: 3, SampleFamily.ines: 4]
        members = all.map { id, name, battery in
            let seen = kind == .offline ? lastNews : Self.evening.addingTimeInterval(-20), last = day(id).samples(on: seen).last { $0.sample.observedAt <= seen }?.sample
            var person = Person(id: id, name: name, sharing: .on, movement: last?.tracking?.movement ?? .unknown, position: last.map { .init(point: $0.point, accuracy: 12, seenAt: seen) },
                                batteryPercent: battery, lastConnected: seen, timeZone: zone(id), look: looks[id] ?? 0)
            person.showsDays = id != SampleFamily.ines
            person.historyDays = id == SampleFamily.ines ? 0 : id == SampleFamily.vera ? 30 : 7
            return person
        }
    }

    private var lastNews: Date { Self.evening.addingTimeInterval(-124 * 60) }
    private func zone(_ id: Person.ID) -> TimeZone { kind == .away && id == SampleFamily.leon ? TimeZone(identifier: "Europe/Berlin")! : SampleFamily.zone }

    var yours: SampleDay { day(SampleFamily.you) }
    var refreshedAt: Date? { kind == .offline ? lastNews : nil }

    func people(in group: SharingGroup.ID) -> [Person] { members }
    func places(in group: SharingGroup.ID) -> [SavedPlace] { [] }
    func history(of person: Person.ID, in group: SharingGroup.ID) -> (any SavedHistory)? {
        person == SampleFamily.ines ? nil : Shelf(day: day(person), isSlow: kind == .slow, now: Self.evening)
    }
    func road(near point: Point) -> String? { address(near: point)?.title }
    func address(near point: Point) -> Address? {
        Self.addresses.map { ($0.address, $0.point.meters(to: point)) }.min { $0.1 < $1.1 }.flatMap { $0.1 < 20_000 ? $0.0 : nil }
    }
    func isSharing(with group: SharingGroup.ID) -> Bool { shares }
    func setSharing(_ sharing: Bool, with group: SharingGroup.ID) { shares = sharing }

    private func day(_ person: Person.ID) -> SampleDay {
        SampleDay(Self.week(person, isAway: kind == .away), now: kind == .offline ? lastNews : Self.evening, zone: zone(person))
    }

    /// A Saturday that can't be read, and with a slow connection a Wednesday that never comes.
    @MainActor
    private final class Shelf: PagedHistory {
        let hasNoStore = false
        private let day: SampleDay, isSlow: Bool, now: Date

        init(day: SampleDay, isSlow: Bool, now: Date) { (self.day, self.isSlow, self.now) = (day, isSlow, now) }

        func history(from: Date, to: Date, cursor: CapturePageCursor?) async throws -> CapturePage {
            let ago = Int((now.timeIntervalSince(from) / 86_400).rounded(.down))
            while isSlow, ago == 1 { try await Task.sleep(for: .seconds(60)) }
            if ago == 5 { throw GroupProblem.offline }
            return try await day.history(from: from, to: to, cursor: cursor)
        }
    }

    // MARK: Places

    /// Points as they lie on the design's map of Chelsea and Battersea, 12.27 meters apart.
    private static func line(_ pairs: [Double]) -> [Point] {
        stride(from: 0, to: pairs.count, by: 2).map { spot(pairs[$0], pairs[$0 + 1]) }
    }
    private static func spot(_ x: Double, _ y: Double) -> Point {
        Point(latitude: 51.4862, longitude: -0.1613).moved(east: (x - 266) * 0.01227, north: (259 - y) * 0.01227)
    }
    /// The same for the one of Frankfurt, 13.39 meters apart.
    private static func main(_ pairs: [Double]) -> [Point] {
        stride(from: 0, to: pairs.count, by: 2).map { Point(latitude: 50.1136, longitude: 8.6644).moved(east: (pairs[$0] - 305) * 0.01339, north: (333 - pairs[$0 + 1]) * 0.01339) }
    }

    private static let hospital = spot(266, 259), prince = spot(275, 364), church = spot(186, 274), high = spot(75, 133), albert = spot(234, 324), sloane = spot(280, 209), exhibition = spot(182, 126)
    private static let foulis = spot(200, 219), thurloe = spot(200, 184), king = spot(180, 252), tite = spot(252, 268)
    private static let westend = main([305, 333])[0], bockenheim = main([203, 203])[0], nordend = main([130, 216])[0], mozart = main([121, 120])[0]

    private static let addresses: [(point: Point, address: Address)] = [
        (hospital, Address(title: "Royal Hospital Road", area: "Chelsea", town: "London")), (prince, Address(title: "Prince of Wales Drive", area: "Battersea", town: "London")),
        (church, Address(title: "Old Church Street", area: "Chelsea", town: "London")), (high, Address(title: "Kensington High Street", area: "Kensington", town: "London")),
        (albert, Address(title: "Albert Bridge Road", area: "Battersea", town: "London")), (sloane, Address(title: "Sloane Square", area: "Chelsea", town: "London")),
        (exhibition, Address(title: "Exhibition Road", area: "South Kensington", town: "London")), (foulis, Address(title: "Foulis Terrace", area: "Chelsea", town: "London")),
        (thurloe, Address(title: "Thurloe Street", area: "Brompton", town: "London")), (king, Address(title: "King’s Road", area: "Chelsea", town: "London")), (tite, Address(title: "Tite Street", area: "Chelsea", town: "London")),
        (westend, Address(title: "Kettenhofweg", area: "Westend", town: "Frankfurt am Main")), (bockenheim, Address(title: "Leipziger Straße", area: "Bockenheim", town: "Frankfurt am Main")),
        (nordend, Address(title: "Oeder Weg", area: "Nordend", town: "Frankfurt am Main")),
        (mozart, Address(title: "Wolfgang-Amadeus-Mozart-Straße\u{00A0}148", second: "Flat 12, 60322 Frankfurt am Main", town: "Frankfurt am Main")),
    ]

    private static let run = line([266, 259, 248, 274, 241, 286, 247, 286, 275, 277, 319, 269, 322, 284, 326, 321, 327, 343, 319, 351, 275, 364])
    private static let home = line([275, 364, 241, 360, 234, 324, 228, 310, 219, 294, 241, 286, 248, 274, 266, 259])
    private static let longWayHome = line([275, 364, 319, 351, 327, 343, 326, 321, 322, 284, 319, 269, 294, 245, 266, 259])
    private static let toChurch = line([266, 259, 248, 274, 243, 283, 229, 265, 221, 248, 208, 257, 186, 274])
    private static let toHigh = line([186, 274, 176, 236, 160, 223, 151, 210, 134, 182, 123, 125, 105, 120, 75, 133])
    private static let toAlbert = line([75, 133, 105, 120, 123, 125, 153, 129, 182, 126, 186, 174, 186, 190, 208, 205, 195, 226, 208, 257, 219, 294, 228, 310, 234, 324])
    private static let toSloane = line([266, 259, 294, 245, 288, 226, 280, 209])
    private static let fromSloane = line([280, 209, 271, 167, 258, 124, 226, 122, 153, 129, 123, 125, 105, 120, 75, 133])
    private static let toExhibition = line([75, 133, 105, 120, 123, 125, 153, 129, 182, 126])

    // MARK: Days

    private static func at(_ hour: Double, _ minute: Double) -> Double { hour * 60 + minute }

    /// What each of them did, by how many days ago it was.
    private static func week(_ person: Person.ID, isAway: Bool) -> [Int: [Leg]] {
        switch person {
        case SampleFamily.nora: return [
            0: [.rest(hospital, 0, at(5, 46)), .move(run, at(5, 46), at(6, 10), .running), .rest(prince, at(6, 10), at(6, 48)), .move(home, at(6, 48), at(7, 12), .walking),
                .rest(hospital, at(7, 12), at(9, 50)), .move(toChurch, at(9, 50), at(10, 8), .walking), .rest(church, at(10, 8), at(11, 20)), .move(toHigh, at(11, 20), at(11, 30), .automotive),
                .rest(high, at(11, 30), at(15, 46)), .move(toAlbert, at(15, 46), at(16, 10), .automotive), .rest(albert, at(16, 10), 1440)],
            1: [.rest(hospital, 0, at(7, 35)), .move(toSloane, at(7, 35), at(7, 47), .walking), .rest(sloane, at(7, 47), at(8, 5)), .move(fromSloane, at(8, 5), at(8, 22), .automotive),
                .rest(high, at(8, 22), at(12, 10)), .move(toExhibition, at(12, 10), at(12, 28), .walking), .rest(exhibition, at(12, 28), at(13, 5)), .move(toExhibition.reversed(), at(13, 5), at(13, 23), .walking),
                .rest(high, at(13, 23), at(16, 5)), .move(toHigh.reversed(), at(16, 5), at(16, 17), .automotive), .rest(church, at(16, 17), at(16, 50)), .move(toChurch.reversed(), at(16, 50), at(17, 8), .walking),
                .rest(hospital, at(17, 8), at(18, 20)), .move(run, at(18, 20), at(18, 44), .running), .rest(prince, at(18, 44), at(18, 55)), .move(home, at(18, 55), at(19, 19), .walking), .rest(hospital, at(19, 19), 1440)],
            2: [.rest(hospital, 0, at(8, 20)), .move(toChurch, at(8, 20), at(8, 38), .walking), .rest(church, at(8, 38), at(9, 10)), .move(toHigh, at(9, 10), at(9, 20), .automotive), .rest(high, at(9, 20), at(13, 10.5)),
                .rest(prince, at(13, 52), at(15, 30)), .move(longWayHome, at(15, 30), at(16, 0), .walking), .rest(hospital, at(16, 0), 1440)],
            3: [.rest(hospital, 0, 1440)],
        ]
        case SampleFamily.leon where isAway:
            let end: [Leg] = [.rest(mozart, 0, 1440)]
            return [0: end, 1: end, 2: [
                .rest(westend, 0, at(8, 5)), .move(main([305, 333, 277, 344, 260, 341, 249, 285, 231, 257, 213, 238, 203, 203]), at(8, 5), at(8, 19), .cycling),
                .rest(bockenheim, at(8, 19), at(12, 40)), .move(main([203, 203, 187, 213, 171, 225, 153, 191, 147, 203, 130, 216]), at(12, 40), at(12, 58), .walking),
                .rest(nordend, at(12, 58), at(15, 18)), .move(main([130, 216, 147, 203, 153, 190, 80, 207, 73, 139, 80, 132, 121, 120]), at(15, 18), at(15, 30), .automotive), .rest(mozart, at(15, 30), 1440)]]
        case SampleFamily.leon:
            return usually([.rest(foulis, 0, at(9, 12)), .move([foulis, exhibition, high], at(9, 12), at(9, 42), .cycling), .rest(high, at(9, 42), at(15, 10)),
                            .move([high, exhibition, foulis], at(15, 10), at(15, 38), .cycling), .rest(foulis, at(15, 38), 1440)], foulis)
        case SampleFamily.vera:
            return usually([.rest(albert, 0, at(8, 4)), .move(toAlbert.reversed(), at(8, 4), at(8, 40), .automotive), .rest(high, at(8, 40), at(16, 52)),
                            .move(toHigh.reversed() + toChurch.reversed(), at(16, 52), at(17, 50), .automotive)], high)
        case SampleFamily.otto: return usually([.rest(albert, 0, at(12, 0)), .move([albert, church, thurloe], at(12, 0), at(12, 40), .walking), .rest(thurloe, at(12, 40), 1440)], thurloe)
        case SampleFamily.ines: return usually([.rest(spot(214, 276), 0, 1440)], king)
        default: return usually([.rest(tite, 0, at(8, 48)), .move([tite, church, king], at(8, 48), at(9, 18), .walking), .rest(king, at(9, 18), 1440)], king)
        }
    }

    /// This today, and before that quiet days in one place.
    private static func usually(_ today: [Leg], _ place: Point) -> [Int: [Leg]] {
        var days = Dictionary(uniqueKeysWithValues: (1..<30).map { ($0, [Leg.rest(place, 0, 1440)]) })
        days[0] = today
        return days
    }
}
