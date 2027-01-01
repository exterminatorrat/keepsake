/// Public streets in Chelsea and Kew for the made-up family. Nobody lives at any of these points.
enum SampleStreets {
    typealias Point = DayJournal.Point

    private static func line(_ pairs: [Double]) -> [Point] {
        stride(from: 0, to: pairs.count, by: 2).map { Point(latitude: pairs[$0], longitude: pairs[$0 + 1]) }
    }

    static let home = walk.last!
    static let start = drive.first!
    static let school = toSchool.last!
    static let leon = Point(latitude: 51.49068, longitude: -0.17525)
    static let vera = Point(latitude: 51.49064, longitude: -0.16743)
    static let otto = Point(latitude: 51.48603, longitude: -0.17403)

    static let kingsRoad = Point(latitude: 51.48720, longitude: -0.16970)
    static let overTheBridge = line([51.4700, -0.1680, 51.4752, -0.1672, 51.4823, -0.1668, 51.4850, -0.1690, 51.4868, -0.1700, 51.4905, -0.1722])

    /// The long way from Dovehouse Street to Old Church Street.
    static let round = line([51.48954, -0.17202, 51.48998, -0.17275, 51.48899, -0.17528, 51.48938, -0.17560, 51.48804, -0.17761,
                             51.48679, -0.17578, 51.48734, -0.17402])

    static let names: [(name: String, point: Point)] = [
        ("Kew Road", start), ("Fulham Road", walk.first!), ("Fulham Road", Point(latitude: 51.4854, longitude: -0.1820)),
        ("Fulham Road", Point(latitude: 51.4867, longitude: -0.1796)), ("Fulham Road", Point(latitude: 51.4873, longitude: -0.1787)),
        ("Fulham Road", Point(latitude: 51.4894, longitude: -0.1756)), ("Dovehouse Street", home),
        ("Old Church Street", toCorner.last!), ("Park Walk", school), ("Albert Bridge Road", toPark.last!),
        ("Foulis Terrace", leon), ("Ixworth Place", vera), ("Mulberry Walk", otto),
        ("King’s Road", kingsRoad), ("Sydney Street", overTheBridge.last!),
    ]

    static let drive = line([51.47444, -0.29215, 51.47421, -0.29225, 51.47386, -0.28972, 51.47366, -0.28944, 51.47341, -0.28660,
                             51.47038, -0.28779, 51.46780, -0.28828, 51.46789, -0.28738, 51.46780, -0.28518, 51.46799, -0.28288,
                             51.46879, -0.27939, 51.46907, -0.27706, 51.46951, -0.27553, 51.47710, -0.26354, 51.48160, -0.25823,
                             51.48251, -0.25768, 51.48328, -0.25639, 51.48503, -0.25516, 51.48640, -0.25258, 51.48722, -0.25243,
                             51.48752, -0.25215, 51.49045, -0.24439, 51.49117, -0.24153, 51.49137, -0.24006, 51.49137, -0.23575,
                             51.49097, -0.23132, 51.49124, -0.22610, 51.49133, -0.21973, 51.49083, -0.21691, 51.49080, -0.21356,
                             51.49053, -0.21051, 51.49058, -0.20914, 51.49095, -0.20691, 51.48905, -0.20576, 51.48832, -0.20405,
                             51.48536, -0.20248, 51.48151, -0.19928, 51.47992, -0.19865, 51.48048, -0.19764, 51.48002, -0.19549,
                             51.48029, -0.19249, 51.48014, -0.19005, 51.48048, -0.18889, 51.48098, -0.18946, 51.48144, -0.18959,
                             51.48210, -0.18831, 51.48239, -0.18671])
    static let walk = line([51.48239, -0.18671, 51.48303, -0.18590, 51.48438, -0.18382, 51.48536, -0.18196, 51.48601, -0.18090,
                            51.48670, -0.17963, 51.48938, -0.17560, 51.48920, -0.17540, 51.48899, -0.17528, 51.48993, -0.17294,
                            51.48998, -0.17270, 51.48967, -0.17232, 51.48954, -0.17202, 51.48890, -0.17140])
    static let toCorner = line([51.48890, -0.17140, 51.48954, -0.17202, 51.48967, -0.17232, 51.48998, -0.17275, 51.48899, -0.17528,
                                51.48802, -0.17444])
    static let toSchool = line([51.48802, -0.17444, 51.48734, -0.17402, 51.48679, -0.17578, 51.48587, -0.17808])
    static let toPark = line([51.48587, -0.17808, 51.48612, -0.17752, 51.48565, -0.17694, 51.48228, -0.17354, 51.48233, -0.17343,
                              51.48230, -0.17329, 51.48209, -0.17320, 51.48203, -0.17332, 51.48006, -0.17154, 51.48020, -0.17140,
                              51.48036, -0.17087, 51.48107, -0.16774, 51.48127, -0.16635, 51.48102, -0.16616, 51.48104, -0.16599,
                              51.48110, -0.16601, 51.48114, -0.16583, 51.48099, -0.16573, 51.48083, -0.16520, 51.48057, -0.16514,
                              51.48007, -0.16476, 51.47979, -0.16465, 51.47981, -0.16456, 51.47968, -0.16401])
}
