import CoreGraphics
import MapKit

/// How the map stands so that a whole route, or one leg of it, lies in what the buttons and the panel leave free.
/// Only geometry: the map's own points, in which a straight line stays straight, and points of the screen.
struct RouteFit: Equatable, Sendable {
    /// The middle of the route on the map.
    let center: CGPoint
    /// Where that is on the screen: the middle of what is free.
    let spot: CGPoint
    /// How many of the map's points one point of the screen shows.
    let scale: CGFloat
    /// The whole screen, with what is behind the panel.
    let size: CGSize

    /// The space between the route and what covers the map, for its line, its ends and their names.
    static let padding: CGFloat = 32
    /// The closest the map comes, in meters for one point of the screen. About a street block on each side of a visit.
    static let closest: CGFloat = 0.9
    /// How far around the world the map's points go.
    static let world: CGFloat = 268_435_456

    /// `free` is the part of the screen nothing covers. `nearest` is the smallest scale allowed.
    init?(_ points: [CGPoint], in size: CGSize, free: CGRect, padding: CGFloat = RouteFit.padding, nearest: CGFloat) {
        guard let first = points.first, size.width > 0, size.height > 0 else { return nil }
        // Across the date line the shorter way around is the one that was taken.
        let near = points.map { point -> CGPoint in
            let away = point.x - first.x
            return CGPoint(x: away > Self.world / 2 ? point.x - Self.world : away < -Self.world / 2 ? point.x + Self.world : point.x, y: point.y)
        }
        let left = near.map(\.x).min()!, right = near.map(\.x).max()!, top = near.map(\.y).min()!, bottom = near.map(\.y).max()!
        // A panel that covers nearly everything still gets a map that makes sense behind it.
        let screen = CGRect(origin: .zero, size: size), open = free.intersection(screen)
        let room = open.isNull || open.width < 1 || open.height < 1 ? screen : open
        let width = max(room.width - 2 * padding, room.width / 3), height = max(room.height - 2 * padding, room.height / 3)
        center = CGPoint(x: (left + right) / 2, y: (top + bottom) / 2)
        spot = CGPoint(x: room.midX, y: room.midY)
        scale = max(nearest, (right - left) / width, (bottom - top) / height)
        self.size = size
    }

    /// What the whole screen shows, in the map's points.
    var region: CGRect {
        CGRect(x: center.x - spot.x * scale, y: center.y - spot.y * scale, width: size.width * scale, height: size.height * scale)
    }

    /// Where a point of the map is on the screen.
    func place(_ point: CGPoint) -> CGPoint {
        CGPoint(x: spot.x + (point.x - center.x) / scale, y: spot.y + (point.y - center.y) / scale)
    }
}

extension RouteFit {
    /// A route in lines, or a single point for a visit. Nil when there is nothing to show, as for missing time.
    init?(_ lines: [[DayJournal.Point]], in size: CGSize, free: CGRect, padding: CGFloat = RouteFit.padding, closest: CGFloat = RouteFit.closest) {
        let points = lines.flatMap { $0 }.map { MKMapPoint($0.coordinate) }
        guard let first = points.first else { return nil }
        self.init(points.map { CGPoint(x: $0.x, y: $0.y) }, in: size, free: free, padding: padding,
                  nearest: closest * MKMapPointsPerMeterAtLatitude(first.coordinate.latitude))
    }

    /// One row of a day: the way of a journey, or the place of a visit.
    init?(_ row: DayList.Row, in size: CGSize, free: CGRect) {
        self.init(row.point.map { [[$0]] } ?? row.lines, in: size, free: free)
    }

    /// The whole day, with the places where nobody went anywhere.
    init?(_ list: DayList, in size: CGSize, free: CGRect) {
        self.init(list.rows.reversed().flatMap { row in row.point.map { [[$0]] } ?? row.lines }, in: size, free: free)
    }

    var mapRect: MKMapRect { MKMapRect(x: region.minX, y: region.minY, width: region.width, height: region.height) }

    /// For the map that is already there, which is told where to put a place and how far away to stand.
    func target(number: Int = 0, glides: Bool = true) -> MapTarget {
        let place = MKMapPoint(x: center.x, y: center.y), meters = scale / MKMapPointsPerMeterAtLatitude(place.coordinate.latitude)
        return MapTarget(place: place, fit: MapFit(spot: spot, spread: meters / MapTarget.scale), number: number, glides: glides)
    }
}
