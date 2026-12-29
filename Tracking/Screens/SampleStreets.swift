/// Public streets in Chelsea and Kew for the made-up family. Nobody lives at any of these points.
enum SampleStreets {
    typealias Point = DayJournal.Point

    private static func line(_ pairs: [Double]) -> [Point] {
        stride(from: 0, to: pairs.count, by: 2).map { Point(latitude: pairs[$0], longitude: pairs[$0 + 1]) }
    }

    static let home = walk.last!
    static let start = drive.first!
    static let school = toSchool.last!
    static let leon = Point(latitude: 51.4871, longitude: -0.1732)
    static let vera = Point(latitude: 51.4923, longitude: -0.1683)
    static let otto = Point(latitude: 51.4958, longitude: -0.1741)

    static let names: [(name: String, point: Point)] = [
        ("Kew Road", start), ("Fulham Road", walk.first!), ("Fulham Road", Point(latitude: 51.4849, longitude: -0.1828)),
        ("Fulham Road", Point(latitude: 51.4872, longitude: -0.1765)), ("Sydney Street", home),
        ("Old Church Street", toCorner.last!), ("Park Walk", school), ("Albert Bridge Road", toPark.last!),
        ("Onslow Square", vera), ("Queen’s Gate", otto),
    ]

    static let drive = line([51.4745, -0.2925, 51.4790, -0.2880, 51.4870, -0.2870, 51.4905, -0.2600, 51.4925, -0.2300,
                             51.4890, -0.2100, 51.4804, -0.1950, 51.4815, -0.1905])
    static let walk = line([51.4815, -0.1905, 51.4849, -0.1828, 51.4872, -0.1765, 51.4903, -0.1703, 51.4889, -0.1692])
    static let toCorner = line([51.4889, -0.1692, 51.4903, -0.1703, 51.4880, -0.1745])
    static let toSchool = line([51.4880, -0.1745, 51.4872, -0.1765, 51.4858, -0.1780])
    static let toPark = line([51.4858, -0.1780, 51.4838, -0.1740, 51.4824, -0.1667, 51.4797, -0.1640])
}
