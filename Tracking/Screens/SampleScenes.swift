import Foundation
import Observation

/// Made-up people in single moments, for pictures of one panel: someone driving, a long address, a paused phone.
@Observable @MainActor
final class SampleScene: PeopleSource {
    typealias Point = DayJournal.Point
    typealias Leg = SampleDay.Leg

    static let names = ["nora", "car", "still", "you", "last", "paused", "busy", "large", "running", "cycling", "no-day", "loading", "huge"]

    let now: Date?
    let sync = SyncStatus.localOnly
    let groups = [SharingGroup(id: UUID(uuidString: "00000000-0000-4000-9000-000000000000")!, name: "Sample Family", memberCount: 6, isOwner: true)]
    let yourBattery: Int? = 76
    let account: YourAccount? = YourAccount(email: "hana@example.com", name: "Hana")
    /// Whom the picture is about.
    let subject: Person.ID
    private let isLoading: Bool
    private let days: [Person.ID: [Leg]]
    private let addresses: [(point: Point, address: Address)]
    private var members: [Person] = []
    private var shares = true

    var yours: SampleDay { SampleDay(days[SampleFamily.you] ?? [], now: now) }

    init(_ name: String, morning: Date) {
        let plan = Self.plan(name), clock = morning.addingTimeInterval((plan.minute - Self.at(9, 41)) * 60)
        now = clock
        subject = plan.subject == SampleFamily.you ? Activities.you : plan.subject
        isLoading = name == "loading"
        addresses = plan.addresses
        // Everyone else stands still close by, where the map can show them.
        var days = plan.days
        for (id, east, north) in [(SampleFamily.nora, -0.21, -0.03), (SampleFamily.leon, -0.25, 0.21), (SampleFamily.vera, 0.19, 0.245), (SampleFamily.otto, 0.18, -0.12)] where days[id] == nil {
            let spot = Self.spots[name]?[id] ?? (east, north)
            days[id] = [.rest(plan.middle.moved(east: spot.0, north: spot.1), 0, 1440)]
        }
        self.days = days
        let all: [(UUID, String, Int)] = [(SampleFamily.nora, "Nora", 68), (SampleFamily.leon, "Leon", name == "still" ? 81 : 41), (SampleFamily.vera, "Vera", 54),
                                          (SampleFamily.otto, "Otto", 9), (SampleFamily.ines, "Ines", 50)]
        members = all.enumerated().compactMap { look, one in
            let (id, name, battery) = one
            if id == SampleFamily.ines, plan.subject == id {
                return Person(id: id, name: name, sharing: .paused, pausedAt: clock.addingTimeInterval(-71 * 60), lastConnected: clock, timeZone: SampleFamily.zone, look: look)
            }
            guard let legs = days[id] else { return nil }
            let seen = Self.seen(id, clock)
            let last = SampleDay(legs, now: seen).samples(on: seen).last?.sample
            return Person(id: id, name: name, sharing: last == nil ? .waiting : .on, movement: last?.tracking?.movement ?? .unknown,
                          position: last.map { .init(point: $0.point, accuracy: 12, seenAt: seen) }, batteryPercent: last == nil ? nil : battery,
                          lastConnected: seen, timeZone: SampleFamily.zone, look: look)
        }
    }

    /// Where the others are on some of the pictures, in kilometers from the one it is about.
    private static let spots: [String: [Person.ID: (Double, Double)]] = [
        "still": [SampleFamily.vera: (0.261, 0.22), SampleFamily.nora: (0.211, -0.033), SampleFamily.otto: (0.156, -0.215)],
        "you": [SampleFamily.leon: (-0.235, 0.141), SampleFamily.nora: (0.167, 0.184), SampleFamily.vera: (0.257, -0.014), SampleFamily.otto: (0.117, -0.188)],
        "large": [SampleFamily.leon: (-0.235, 0.141), SampleFamily.nora: (0.167, 0.184), SampleFamily.vera: (0.184, -0.014), SampleFamily.otto: (-0.193, -0.1)],
        "last": [SampleFamily.nora: (-0.135, 0.083)],
    ]

    /// When each of them was last heard from.
    private static func seen(_ id: Person.ID, _ clock: Date) -> Date { clock.addingTimeInterval(id == SampleFamily.otto ? -18 * 60 : -20) }

    func people(in group: SharingGroup.ID) -> [Person] { members }
    func places(in group: SharingGroup.ID) -> [SavedPlace] { [] }
    func history(of person: Person.ID, in group: SharingGroup.ID) -> (any SavedHistory)? {
        isLoading && person == subject ? NeverRead() : SampleDay(days[person] ?? [], now: now.map { Self.seen(person, $0) })
    }
    func address(near point: Point) -> Address? {
        addresses.map { ($0.address, $0.point.meters(to: point)) }.min { $0.1 < $1.1 }.flatMap { $0.1 < 900 ? $0.0 : nil }
    }
    func road(near point: Point) -> String? { address(near: point)?.title }
    func isSharing(with group: SharingGroup.ID) -> Bool { shares }
    func setSharing(_ sharing: Bool, with group: SharingGroup.ID) { shares = sharing }

    // MARK: Moments

    private struct Plan {
        var minute: Double
        let subject: UUID
        let days: [UUID: [Leg]]
        let addresses: [(point: Point, address: Address)]

        /// Where the one it is about is at the end.
        var middle: Point {
            switch days[subject]?.last {
            case .rest(let point, _, _): point
            case .move(let line, _, _, _): line.last!
            case nil: SampleStreets.home
            }
        }
    }

    private static func at(_ hour: Double, _ minute: Double) -> Double { hour * 60 + minute }
    private static func place(_ title: String, _ second: String? = nil, _ area: String?, _ town: String) -> Address {
        Address(title: title, second: second, area: area, town: town)
    }

    private static func plan(_ name: String) -> Plan {
        let you = SampleFamily.you, road = SampleStreets.drive, morning = at(9, 41)
        switch name {
        case "car":
            let guy = Point(latitude: 45.4953, longitude: -73.5783), peel = Point(latitude: 45.5006, longitude: -73.5725), bleury = Point(latitude: 45.5056, longitude: -73.5671)
            let mile = Point(latitude: 45.5231, longitude: -73.6012), avenue = Point(latitude: 45.5112, longitude: -73.5752), home = Point(latitude: 45.5271, longitude: -73.5950)
            return Plan(minute: morning, subject: SampleFamily.vera, days: [
                SampleFamily.vera: [.rest(home, 0, at(7, 20)), .move([home, mile], at(7, 20), at(7, 34), .walking), .rest(mile, at(7, 34), at(9, 23)),
                                    .move([mile, avenue, bleury, peel, guy], at(9, 23), morning, .automotive)],
                you: [.rest(guy.moved(east: -3.26, north: -2.97), 0, 1440)],
            ], addresses: [(guy, place("Saint-Catherine Street West", "Montréal, Québec", "Shaughnessy Village", "Montréal")), (mile, place("Saint-Viateur Street West", "Montréal, Québec", "Mile End", "Montréal")),
                           (home, place("Rue Waverly", "Montréal, Québec", nil, "Montréal"))])
        case "still":
            let temple = Point(latitude: 31.2235, longitude: 121.4450), avenue = Point(latitude: 31.2319, longitude: 121.5190)
            return Plan(minute: morning, subject: SampleFamily.leon, days: [
                SampleFamily.leon: [.rest(temple, 0, at(8, 12)), .move(way(temple, avenue, 7.6), at(8, 12), at(8, 41), .cycling), .rest(avenue, at(8, 41), 1440)],
                you: [.rest(avenue.moved(east: 2.9, north: -1.78), 0, 1440)],
            ], addresses: [(temple, place("愚园路", "静安区", "静安寺", "上海市")), (avenue, place("中建大厦东塔", "浦东新区世纪大道1568号", "陆家嘴", "上海市"))])
        case "you":
            let warte = Point(latitude: 50.1195, longitude: 8.6525), middle = warte.moved(east: 0.77, north: 0.07), opera = warte.moved(east: 0.25, north: -0.36)
            return Plan(minute: morning, subject: you, days: [
                you: [.rest(warte, 0, at(8, 20)), .move(way(warte, middle, 0.9), at(8, 20), at(8, 33), .walking), .rest(middle, at(8, 33), at(9, 6)),
                      .move(way(middle, opera, 0.8), at(9, 6), at(9, 19), .walking), .rest(opera, at(9, 19), 1440)],
            ], addresses: [(warte, place("Bockenheimer Landstraße 102", "60325 Frankfurt am Main", "Westend", "Frankfurt am Main")), (middle, place("Bockenheimer Landstraße 24", "60323 Frankfurt am Main", "Westend", "Frankfurt am Main")),
                           (opera, place("Wolfgang-Amadeus-Mozart-Straße\u{00A0}148", "60322 Frankfurt am Main", "Innenstadt", "Frankfurt am Main"))])
        case "large", "huge", "cycling":
            let start = Point(latitude: 50.1262, longitude: 8.7105), middle = start.moved(east: -1.45, north: -0.4), end = start.moved(east: -0.48, north: -0.17)
            return Plan(minute: morning, subject: you, days: [
                you: [.rest(start, 0, at(7, 10)), .move(way(start, middle, 1.7), at(7, 10), at(7, 31), .walking), .rest(middle, at(7, 31), at(9, 32)),
                      .move(way(middle, end, 2.2), at(9, 32), morning, .cycling)],
            ], addresses: [(start, place("Berger Straße 210", "60385 Frankfurt am Main", "Bornheim", "Frankfurt am Main")), (middle, place("Oeder Weg 58", "60318 Frankfurt am Main", "Westend", "Frankfurt am Main")),
                           (end, place("Wolfgang-Amadeus-Mozart-Straße\u{00A0}148", "60322 Frankfurt am Main", "Innenstadt", "Frankfurt am Main"))])
        case "last":
            let home = road.cut(5.2, 5.21)[0], drive = road.cut(5.2, 9.1), end = drive.last!
            return Plan(minute: morning, subject: SampleFamily.otto, days: [
                SampleFamily.otto: [.rest(home, 0, at(7, 42)), .move(drive, at(7, 42), at(8, 7), .automotive), .rest(end, at(8, 7), 1440)],
                you: [.rest(end.moved(east: 1.6, north: 1.36), 0, 1440)],
            ], addresses: [(home, place("Dawes Road", nil, "Fulham", "London")), (end, place("Thurloe Street", nil, "Brompton", "London"))])
        case "paused":
            let ride = road.cut(0.2, 4.4)
            return Plan(minute: morning, subject: SampleFamily.ines, days: [
                SampleFamily.ines: [.rest(ride[0], 0, at(6, 45)), .move(ride, at(6, 45), at(7, 11), .cycling), .rest(ride.last!, at(7, 11), at(8, 30))],
                you: [.rest(road.last!.moved(east: 0.5, north: 0.3), 0, 1440)],
            ], addresses: [(ride[0], place("Putney High Street", nil, "Putney", "London")), (ride.last!, place("King Street", nil, "Hammersmith", "London"))])
        case "busy", "running": return busy
        case "no-day":
            return Plan(minute: morning, subject: SampleFamily.nora, days: [SampleFamily.nora: [], you: [.rest(road.last!, 0, 1440)]], addresses: [])
        default:
            let home = Point(latitude: 51.4924, longitude: -0.1711), bridge = Point(latitude: 51.4770, longitude: -0.1600)
            let church = Point(latitude: 51.4935, longitude: -0.1815), end = Point(latitude: 51.5005, longitude: -0.1870)
            return Plan(minute: morning, subject: SampleFamily.nora, days: [
                SampleFamily.nora: [.rest(home, 0, at(6, 40)), .move(way(home, bridge, 2.74), at(6, 40), at(6, 58), .cycling), .rest(bridge, at(6, 58), at(7, 55)),
                                    .move(way(bridge, church, 3.04), at(7, 55), at(8, 10), .automotive), .rest(church, at(8, 10), at(9, 29)),
                                    .move(way(church, end, 0.93), at(9, 29), morning, .walking)],
                you: [.rest(end.moved(east: 0.9, north: 0.8), 0, 1440)],
            ], addresses: [(home, place("Sloane Avenue", nil, "Chelsea", "London")), (bridge, place("Battersea Park Road", nil, "Battersea", "London")),
                           (church, place("Old Church Street", nil, "Chelsea", "London")), (end, place("Kensington High Street", nil, "Kensington", "London"))])
        }
    }

    /// A whole working day in Shanghai, at 18:42.
    private static var busy: Plan {
        let home = Point(latitude: 31.1750, longitude: 121.4250)
        /// So many kilometers from home, and so many degrees from north.
        func spot(_ kilometers: Double, _ degrees: Double) -> Point {
            home.moved(east: kilometers * sin(degrees * .pi / 180), north: kilometers * cos(degrees * .pi / 180))
        }
        let change = spot(0.87, 40), square = spot(8, 38), zhang = spot(7.35, 41), library = spot(3.94, 70), avenue = spot(10.5, 62)
        let garden = spot(9.72, 64.5), longyang = spot(0.72, 75), park = spot(2.9, 105)
        let evening = at(18, 42)
        return Plan(minute: evening, subject: SampleFamily.leon, days: [
            SampleFamily.leon: [
                .rest(home, 0, at(7, 41)), .move(way(home, change, 0.9), at(7, 41), at(7, 53), .walking), .rest(change, at(7, 53), at(8, 5)),
                .move(way(change, square, 10.8), at(8, 5), at(8, 35), .automotive), .rest(square, at(8, 35), at(10, 10)),
                .move(way(square, zhang, 0.8), at(10, 10), at(10, 22), .walking), .rest(zhang, at(10, 22), at(12, 50)),
                .move(way(zhang, library, 5.4), at(12, 50), at(13, 15), .cycling), .rest(library, at(13, 15), at(14, 40)),
                .move(way(library, avenue, 8.3), at(14, 40), at(15, 5), .automotive), .rest(avenue, at(15, 5), at(16, 30)),
                .move(way(avenue, garden, 1.02), at(16, 30), at(16, 44), .walking), .rest(garden, at(16, 44), at(17, 20)),
                .move(way(garden, longyang, 9.88), at(17, 20), at(17, 52), .automotive), .rest(longyang, at(17, 52), at(18, 24)),
                .move(way(longyang, park, 3.2), at(18, 24), evening, .running),
            ],
            SampleFamily.you: [.rest(park.moved(east: 3.9, north: 3.44), 0, 1440)],
        ], addresses: [
            (home, place("Hengshan Road", nil, "Xuhui", "Shanghai")), (change, place("Tianyaoqiao Road", nil, "Xuhui", "Shanghai")), (square, place("People’s Square", "Huangpu", "People’s Square", "Shanghai")), (zhang, place("Zhangyang Road", nil, "Huangpu", "Shanghai")),
            (library, place("Pudong Library", "Pudong", "Pudong", "Shanghai")), (avenue, place("Century Avenue", "Pudong", "Lujiazui", "Shanghai")), (garden, place("Yuyuan Garden", "Huangpu", "Yuyuan", "Shanghai")),
            (longyang, place("Longyang Road", "Pudong", "Longyang", "Shanghai")), (park, place("Century Park", nil, "Century Park", "Shanghai")),
        ])
    }

    /// A bend between two places that is as long as it should be.
    private static func way(_ a: Point, _ b: Point, _ kilometers: Double) -> [Point] {
        let east = (b.longitude - a.longitude) * 111.32 * cos(a.latitude * .pi / 180), north = (b.latitude - a.latitude) * 110.57
        func bend(_ depth: Double) -> [Point] {
            (0...36).map { step in
                let part = Double(step) / 36, turn = part * Double.pi
                let sway: Double = sin(turn) + 0.28 * sin(3 * turn) - 0.16 * sin(4 * turn), side = depth * sway
                return a.moved(east: east * part - north * side, north: north * part + east * side)
            }
        }
        var low = 0.0, high = 3.0
        for _ in 0..<24 {
            let middle = (low + high) / 2, line = bend(middle)
            if zip(line, line.dropFirst()).reduce(0, { $0 + $1.0.meters(to: $1.1) }) < kilometers * 1000 { low = middle } else { high = middle }
        }
        return bend(low)
    }
}

/// A day that is never read, for the picture of waiting for it.
@MainActor
private final class NeverRead: PagedHistory {
    let hasNoStore = false
    func history(from: Date, to: Date, cursor: CapturePageCursor?) async throws -> CapturePage {
        while true { try await Task.sleep(for: .seconds(60)) }
    }
}

private extension DayJournal.Point {
    /// This many kilometers away.
    func moved(east: Double, north: Double) -> DayJournal.Point {
        DayJournal.Point(latitude: latitude + north / 110.57, longitude: longitude + east / (111.32 * cos(latitude * .pi / 180)))
    }
}

private extension [DayJournal.Point] {
    /// The piece between two distances from the start, in kilometers. Past its end it goes on along the next known street.
    func cut(_ from: Double, _ to: Double) -> [DayJournal.Point] {
        let line = self + SampleStreets.walk.dropFirst()
        var gone = 0.0, piece: [DayJournal.Point] = []
        for (a, b) in zip(line, line.dropFirst()) {
            let length = a.meters(to: b) / 1000, end = gone + length
            func at(_ place: Double) -> DayJournal.Point {
                let part = length > 0 ? (place - gone) / length : 0
                return DayJournal.Point(latitude: a.latitude + (b.latitude - a.latitude) * part, longitude: a.longitude + (b.longitude - a.longitude) * part)
            }
            if end > from, gone < to {
                if piece.isEmpty { piece.append(at(Swift.max(from, gone))) }
                piece.append(at(Swift.min(to, end)))
            }
            gone = end
        }
        return piece
    }
}
