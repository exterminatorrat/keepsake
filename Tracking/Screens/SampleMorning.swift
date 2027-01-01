import Foundation

/// The same made-up family on a morning when much is going on, for pictures of a full panel.
@MainActor
enum SampleMorning {
    private typealias Streets = SampleStreets

    static func legs(_ person: UUID) -> [SampleDay.Leg]? {
        switch person {
        case SampleFamily.nora:
            [.rest(Streets.home, 0, at(6, 40)),
             .move(Streets.toCorner, at(6, 40), at(6, 58), .running),
             .rest(Streets.toCorner.last!, at(6, 58), at(7, 54)),
             .move(Streets.toSchool, at(7, 54), at(8, 10), .automotive),
             .rest(Streets.school, at(8, 10), at(9, 29)),
             .move([Streets.school] + Streets.walk[5...], at(9, 29), at(9, 49), .walking)]
        case SampleFamily.vera:
            [.rest(Streets.overTheBridge[1], 0, at(6, 58)),
             .move(Array(Streets.overTheBridge[...1].reversed()), at(6, 58), at(7, 14), .walking),
             .rest(Streets.overTheBridge[0], at(7, 14), at(9, 17)),
             .move(Streets.overTheBridge, at(9, 17), at(9, 43), .automotive)]
        case SampleFamily.leon:
            [.rest(Streets.leon, 0, at(8, 3)),
             .move([Streets.leon, Streets.home], at(8, 3), at(8, 15), .walking),
             .rest(Streets.home, at(8, 15), at(8, 30)),
             .move([Streets.home, Streets.leon], at(8, 30), at(8, 41), .walking),
             .rest(Streets.leon, at(8, 41), 1440)]
        case SampleFamily.otto:
            [.rest(Streets.start, 0, at(7, 30)),
             .move(Streets.drive + [Streets.otto], at(7, 30), at(7, 52), .automotive),
             .rest(Streets.otto, at(7, 52), 1440)]
        case SampleFamily.ines:
            [.rest(Streets.vera, 0, at(6, 43)),
             .move([Streets.vera, Streets.toPark.last!], at(6, 43), at(7, 11), .cycling),
             .rest(Streets.toPark.last!, at(7, 11), at(8, 30))]
        case SampleFamily.you:
            [.rest(Streets.toCorner.last!, 0, at(7, 38)),
             .move([Streets.toCorner.last!, Streets.otto], at(7, 38), at(7, 58), .walking),
             .rest(Streets.otto, at(7, 58), at(9, 1)),
             .move([Streets.otto, Streets.kingsRoad], at(9, 1), at(9, 18), .walking),
             .rest(Streets.kingsRoad, at(9, 18), 1440)]
        case SampleFamily.hannah:
            [.rest(Streets.kingsRoad, 0, at(8, 34)),
             .move([Streets.kingsRoad, Streets.home] + Streets.round + [Streets.toSchool.first!], at(8, 34), at(8, 50), .walking),
             .rest(Streets.toSchool.first!, at(8, 50), 1440)]
        default: nil
        }
    }

    private static func at(_ hour: Double, _ minute: Double) -> Double { hour * 60 + minute }
}
