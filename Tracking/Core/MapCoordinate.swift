import CoreLocation
import Foundation

/// Where to draw a saved point on Apple's map.
///
/// The phone reports WGS-84. Map tiles for mainland China use GCJ-02, so an unconverted line lands
/// roughly 100 to 700 m away from its street there. Convert only while drawing. Keep storing, sharing
/// and measuring the original values, and never convert MapKit's own user location.
enum MapCoordinate {
    static func display(latitude: Double, longitude: Double) -> CLLocationCoordinate2D {
        guard usesShiftedMap(latitude: latitude, longitude: longitude) else {
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        let x = longitude - 105, y = latitude - 35
        let wave = (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
        var north = -100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * abs(x).squareRoot() + wave
        north += (20 * sin(y * .pi) + 40 * sin(y / 3 * .pi)) * 2 / 3
        north += (160 * sin(y / 12 * .pi) + 320 * sin(y * .pi / 30)) * 2 / 3
        var east = 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * abs(x).squareRoot() + wave
        east += (20 * sin(x * .pi) + 40 * sin(x / 3 * .pi)) * 2 / 3
        east += (150 * sin(x / 12 * .pi) + 300 * sin(x / 30 * .pi)) * 2 / 3

        // Metres to degrees on the Krasovsky 1940 ellipsoid.
        let radius = 6_378_245.0, eccentricity = 0.00669342162296594323
        let angle = latitude * .pi / 180
        let curve = 1 - eccentricity * sin(angle) * sin(angle)
        return CLLocationCoordinate2D(
            latitude: latitude + north * 180 / (radius * (1 - eccentricity) / (curve * curve.squareRoot()) * .pi),
            longitude: longitude + east * 180 / (radius / curve.squareRoot() * cos(angle) * .pi)
        )
    }

    /// A simplified outline: right in the interior, only approximate within a few kilometres of a land border.
    /// Hong Kong, Macau and Taiwan use unshifted maps.
    static func usesShiftedMap(latitude: Double, longitude: Double) -> Bool {
        guard contains(mainland, latitude, longitude) else { return false }
        return ![hongKong, macau, kinmen, matsu].contains { contains($0, latitude, longitude) }
    }

    private typealias Outline = [(latitude: Double, longitude: Double)]

    private static let mainland: Outline = [
        (49.2, 87.8), (47.1, 85.5), (47.0, 82.7), (45.2, 82.5), (45.0, 80.0), (44.2, 80.4), (43.1, 80.7), (42.2, 80.2), (40.4, 76.4), (39.4, 73.6),
        (37.2, 75.1), (35.5, 77.9), (32.6, 78.8), (30.4, 81.2), (28.2, 85.9), (27.8, 88.9),
        (28.0, 91.7), (29.0, 94.5), (28.3, 97.3), (25.9, 98.6), (24.0, 97.7), (22.0, 99.2),
        (21.3, 101.2), (22.5, 102.4), (22.8, 104.6), (22.9, 105.9), (21.6, 107.9), (20.2, 108.5),
        (18.0, 108.3), (17.8, 110.2), (20.0, 112.0), (21.5, 113.4), (22.0, 114.5), (22.5, 116.5),
        (24.0, 118.65), (25.3, 119.95), (27.0, 121.0), (29.0, 122.6), (31.0, 123.0), (35.0, 120.8),
        (37.4, 123.0), (38.6, 121.6), (39.75, 124.2), (40.9, 125.9), (41.6, 127.8), (42.2, 129.6),
        (42.5, 130.6), (44.9, 131.1), (45.2, 133.0), (48.2, 134.7), (47.7, 131.1), (49.5, 127.8),
        (50.24, 127.56), (50.262, 127.53), (51.3, 126.95), (52.6, 125.8), (53.5, 122.6), (52.2, 120.2), (49.7, 116.8), (47.8, 118.2), (46.7, 119.7),
        (45.0, 112.0), (42.6, 107.4), (42.4, 101.8), (42.7, 96.4), (44.9, 93.0), (45.4, 90.7), (48.0, 88.7)
    ]

    private static let hongKong: Outline = [
        (22.42, 113.85), (22.503, 114.0), (22.545, 114.12), (22.56, 114.23), (22.57, 114.45), (22.1, 114.45), (22.1, 113.83)
    ]

    private static let macau: Outline = [(22.215, 113.535), (22.215, 113.6), (22.105, 113.6), (22.105, 113.548), (22.18, 113.533)]

    private static let kinmen: Outline = [(24.52, 118.21), (24.52, 118.5), (24.38, 118.5), (24.38, 118.21)]

    private static let matsu: Outline = [(26.27, 119.9), (26.27, 120.06), (26.12, 120.06), (26.12, 119.9)]

    private static func contains(_ outline: Outline, _ latitude: Double, _ longitude: Double) -> Bool {
        var inside = false
        var previous = outline[outline.count - 1]
        for point in outline {
            if (point.latitude > latitude) != (previous.latitude > latitude),
               longitude < (previous.longitude - point.longitude) * (latitude - point.latitude)
                / (previous.latitude - point.latitude) + point.longitude {
                inside.toggle()
            }
            previous = point
        }
        return inside
    }
}
