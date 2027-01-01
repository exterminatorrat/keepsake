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
        let plan = Self.plan(name)
        now = morning.addingTimeInterval((plan.minute - Self.at(9, 41)) * 60)
        (subject, days, addresses, isLoading) = (plan.subject, plan.days, plan.addresses, name == "loading")
        let clock = now!
        let all: [(UUID, String, Int)] = [(SampleFamily.nora, "Nora", 68), (SampleFamily.vera, "Vera", 54), (SampleFamily.leon, "Leon", name == "still" ? 81 : 41),
                                          (SampleFamily.otto, "Otto", 9), (SampleFamily.ines, "Ines", 50)]
        members = all.enumerated().compactMap { look, one in
            let (id, name, battery) = one
            if id == SampleFamily.ines, plan.subject == id {
                return Person(id: id, name: name, sharing: .paused, pausedAt: clock.addingTimeInterval(-71 * 60), lastConnected: clock, timeZone: SampleFamily.zone, look: look)
            }
            guard let legs = plan.days[id] else { return nil }
            let seen = clock.addingTimeInterval(id == SampleFamily.otto ? -18 * 60 : -20)
            let last = SampleDay(legs, now: seen).samples(on: seen).last?.sample
            return Person(id: id, name: name, sharing: last == nil ? .waiting : .on, movement: last?.tracking?.movement ?? .unknown,
                          position: last.map { .init(point: $0.point, accuracy: 12, seenAt: seen) }, batteryPercent: last == nil ? nil : battery,
                          lastConnected: seen, timeZone: SampleFamily.zone, look: look)
        }
    }

    func people(in group: SharingGroup.ID) -> [Person] { members }
    func places(in group: SharingGroup.ID) -> [SavedPlace] { [] }
    func history(of person: Person.ID, in group: SharingGroup.ID) -> (any SavedHistory)? {
        isLoading && person == subject ? NeverRead() : SampleDay(days[person] ?? [], now: now)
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
    }

    private static func at(_ hour: Double, _ minute: Double) -> Double { hour * 60 + minute }
    private static func place(_ title: String, _ second: String? = nil, _ area: String, _ town: String) -> Address {
        Address(title: title, second: second, area: area, town: town)
    }

    private static func plan(_ name: String) -> Plan {
        let you = SampleFamily.you, road = SampleStreets.drive, morning = at(9, 41)
        switch name {
        case "car":
            let guy = Point(latitude: 45.4953, longitude: -73.5783), peel = Point(latitude: 45.5006, longitude: -73.5725), bleury = Point(latitude: 45.5056, longitude: -73.5671)
            let mile = Point(latitude: 45.5231, longitude: -73.6012), avenue = Point(latitude: 45.5112, longitude: -73.5752), home = Point(latitude: 45.5262, longitude: -73.5967)
            return Plan(minute: morning, subject: SampleFamily.vera, days: [
                SampleFamily.vera: [.rest(home, 0, at(7, 20)), .move([home, mile], at(7, 20), at(7, 34), .walking), .rest(mile, at(7, 34), at(9, 23)),
                                    .move([mile, avenue, bleury, peel, guy], at(9, 23), morning, .automotive)],
                you: [.rest(guy.moved(east: -3.4, north: -3.1), 0, 1440)],
            ], addresses: [(guy, place("Saint-Catherine Street West", "Montréal, Québec", "Shaughnessy Village", "Montréal")), (mile, place("Saint-Viateur Street West", "Montréal, Québec", "Mile End", "Montréal")),
                           (home, place("Rue Waverly", "Montréal, Québec", "Mile End", "Montréal"))])
        case "still":
            let temple = Point(latitude: 31.2235, longitude: 121.4450), avenue = Point(latitude: 31.2319, longitude: 121.5190)
            return Plan(minute: morning, subject: SampleFamily.leon, days: [
                SampleFamily.leon: [.rest(temple, 0, at(8, 12)), .move(way(temple, avenue, 7.6), at(8, 12), at(8, 41), .cycling), .rest(avenue, at(8, 41), 1440)],
                you: [.rest(avenue.moved(east: 2.9, north: -1.78), 0, 1440)],
            ], addresses: [(temple, place("愚园路", "静安区", "静安寺", "上海市")), (avenue, place("中建大厦东塔", "浦东新区世纪大道1568号", "陆家嘴", "上海市"))])
        case "you":
            let warte = Point(latitude: 50.1195, longitude: 8.6525), middle = Point(latitude: 50.1177, longitude: 8.6625), opera = Point(latitude: 50.1158, longitude: 8.6716)
            return Plan(minute: morning, subject: you, days: [
                you: [.rest(warte, 0, at(8, 20)), .move(way(warte, middle, 0.9), at(8, 20), at(8, 33), .walking), .rest(middle, at(8, 33), at(9, 6)),
                      .move(way(middle, opera, 0.8), at(9, 6), at(9, 19), .walking), .rest(opera, at(9, 19), 1440)],
                SampleFamily.nora: [.rest(warte.moved(east: -0.4, north: 0.9), 0, 1440)],
            ], addresses: [(warte, place("Bockenheimer Landstraße 102", "60325 Frankfurt am Main", "Westend", "Frankfurt am Main")), (middle, place("Bockenheimer Landstraße 24", "60323 Frankfurt am Main", "Westend", "Frankfurt am Main")),
                           (opera, place("Wolfgang-Amadeus-Mozart-Straße\u{00A0}148", "60322 Frankfurt am Main", "Innenstadt", "Frankfurt am Main"))])
        case "large", "huge", "cycling":
            let start = Point(latitude: 50.1262, longitude: 8.7105), middle = Point(latitude: 50.1230, longitude: 8.6960), end = Point(latitude: 50.1177, longitude: 8.6790)
            return Plan(minute: morning, subject: you, days: [
                you: [.rest(start, 0, at(7, 10)), .move(way(start, middle, 1.4), at(7, 10), at(7, 31), .walking), .rest(middle, at(7, 31), at(9, 32)),
                      .move(way(middle, end, 2.2), at(9, 32), morning, .cycling)],
                SampleFamily.nora: [.rest(end.moved(east: -0.7, north: 0.8), 0, 1440)],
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
                SampleFamily.nora: [.rest(road.last!, 0, 1440)], you: [.rest(road.last!.moved(east: 0.5, north: 0.3), 0, 1440)],
            ], addresses: [(ride[0], place("Putney High Street", nil, "Putney", "London")), (ride.last!, place("King Street", nil, "Hammersmith", "London"))])
        case "busy", "running": return busy
        case "no-day":
            return Plan(minute: morning, subject: SampleFamily.nora, days: [SampleFamily.nora: [], you: [.rest(road.last!, 0, 1440)]], addresses: [])
        default:
            let home = road.cut(3.9, 3.91)[0], ride = road.cut(3.9, 6.5), drive = road.cut(6.5, 9.6), walk = road.cut(9.6, 10.5), end = walk.last!
            return Plan(minute: morning, subject: SampleFamily.nora, days: [
                SampleFamily.nora: [.rest(home, 0, at(6, 40)), .move(ride, at(6, 40), at(6, 58), .cycling), .rest(ride.last!, at(6, 58), at(7, 55)),
                                    .move(drive, at(7, 55), at(8, 10), .automotive), .rest(drive.last!, at(8, 10), at(9, 29)), .move(walk, at(9, 29), morning, .walking)],
                you: [.rest(end.moved(east: 0.9, north: 0.8), 0, 1440)],
            ], addresses: [(home, place("Lavender Hill", nil, "Battersea", "London")), (ride.last!, place("King’s Road", nil, "Battersea", "London")),
                           (drive.last!, place("Old Church Street", nil, "Chelsea", "London")), (end, place("Kensington High Street", nil, "Kensington", "London"))])
        }
    }

    /// A whole working day in Shanghai, at 18:42.
    private static var busy: Plan {
        func spot(_ latitude: Double, _ longitude: Double) -> Point { Point(latitude: latitude, longitude: longitude) }
        let home = spot(31.1960, 121.4365), change = spot(31.2262, 121.4702), square = spot(31.2318, 121.4755), zhang = spot(31.2352, 121.4812), library = spot(31.2205, 121.5445)
        let avenue = spot(31.2290, 121.5272), before = spot(31.2246, 121.4980), garden = spot(31.2272, 121.4920), longyang = spot(31.2031, 121.5573), park = spot(31.2152, 121.5510)
        let evening = at(18, 42)
        return Plan(minute: evening, subject: SampleFamily.leon, days: [
            SampleFamily.leon: [
                .rest(home, 0, at(7, 41)), .move(way(home, home.moved(east: 0.5, north: 0.3), 0.9), at(7, 41), at(7, 53), .walking),
                .rest(home.moved(east: 0.5, north: 0.3), at(7, 53), at(8, 5)),
                .move(way(home.moved(east: 0.5, north: 0.3), change, 9.9) + [square], at(8, 5), at(8, 35), .automotive), .rest(square, at(8, 35), at(10, 10)),
                .move(way(square, zhang, 0.8), at(10, 10), at(10, 22), .walking), .rest(zhang, at(10, 22), at(12, 50)),
                .move(way(zhang, library, 5.4), at(12, 50), at(13, 15), .cycling), .rest(library, at(13, 15), at(14, 40)),
                .move(way(library, avenue, 8.2), at(14, 40), at(15, 5), .automotive), .rest(avenue, at(15, 5), at(16, 30)),
                .move(way(before, garden, 1.0), at(16, 30), at(16, 44), .walking), .rest(garden, at(16, 44), at(17, 20)),
                .move(way(garden, longyang, 9.8), at(17, 20), at(17, 52), .automotive), .rest(longyang, at(17, 52), at(18, 24)),
                .move(way(longyang, park, 3.1), at(18, 24), evening, .running),
            ],
            SampleFamily.you: [.rest(park.moved(east: 3.9, north: 3.44), 0, 1440)],
        ], addresses: [
            (home, place("Hengshan Road", nil, "Xuhui", "Shanghai")), (square, place("People’s Square", "Huangpu", "People’s Square", "Shanghai")), (zhang, place("Zhangyang Road", nil, "Huangpu", "Shanghai")),
            (library, place("Pudong Library", "Pudong", "Pudong", "Shanghai")), (avenue, place("Century Avenue", "Pudong", "Lujiazui", "Shanghai")), (garden, place("Yuyuan Garden", "Huangpu", "Yuyuan", "Shanghai")),
            (longyang, place("Longyang Road", "Pudong", "Longyang", "Shanghai")), (park, place("Century Park", nil, "Century Park", "Shanghai")),
        ])
    }

    /// Out to one side and back again, so that it is as long as it should be.
    private static func way(_ a: Point, _ b: Point, _ kilometers: Double) -> [Point] {
        let length = a.meters(to: b) / 1000, side = (kilometers - length) / 2
        guard side > 0.05 else { return [a, b] }
        let east = (b.longitude - a.longitude) * 111.32 * cos(a.latitude * .pi / 180), north = (b.latitude - a.latitude) * 110.57
        let x = -north / max(0.01, length) * side, y = east / max(0.01, length) * side
        return [a, a.moved(east: x, north: y), b.moved(east: x, north: y), b]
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
