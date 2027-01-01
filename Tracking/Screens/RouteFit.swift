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

    /// The closest the map comes to a route, to one visit, to someone who stayed in one place all day, and to a day that can't be shown: meters across what is free.
    static let route: CGFloat = 300, visit: CGFloat = 500, quiet: CGFloat = 1_200, town: CGFloat = 4_000
    /// A face on its pointer, over the place it is about.
    static let face = CGSize(width: 44, height: 52)
    /// How far around the world the map's points go.
    static let world: CGFloat = 268_435_456

    /// `free` is the part of the screen for the route, and `face` someone's place on it, whose picture has to fit there, too.
    /// `nearest` is the smallest scale allowed.
    init?(_ points: [CGPoint], in size: CGSize, free: CGRect, face: CGPoint? = nil, nearest: CGFloat) {
        guard let first = points.first, size.width > 0, size.height > 0 else { return nil }
        // Across the date line the shorter way around is the one that was taken.
        func near(_ point: CGPoint) -> CGPoint {
            let away = point.x - first.x
            return CGPoint(x: away > Self.world / 2 ? point.x - Self.world : away < -Self.world / 2 ? point.x + Self.world : point.x, y: point.y)
        }
        let all = points.map(near), face = face.map(near)
        let left = all.map(\.x).min()!, right = all.map(\.x).max()!, top = all.map(\.y).min()!, bottom = all.map(\.y).max()!
        // A panel that covers nearly everything still gets a map that makes sense behind it.
        let screen = CGRect(origin: .zero, size: size), open = free.intersection(screen)
        let room = open.isNull || open.width < 1 || open.height < 1 ? screen : open
        /// How far out the map has to be for two things with a size of their own to be this far apart.
        func apart(_ distance: CGFloat, _ room: CGFloat, _ taken: CGFloat) -> CGFloat { distance / max(room - taken, room / 3) }
        let half = Self.face.width / 2
        var scale = max(nearest, apart(right - left, room.width, 0), apart(bottom - top, room.height, 0))
        if let face {
            scale = max(scale, apart(face.x - left, room.width, half), apart(right - face.x, room.width, half),
                        apart(bottom - face.y, room.height, Self.face.height))
        }
        // The middle of everything that shows, the face with its own size among it.
        let box = (left: min(left, (face?.x ?? left) - (face == nil ? 0 : half * scale)), right: max(right, (face?.x ?? right) + (face == nil ? 0 : half * scale)),
                   top: min(top, (face?.y ?? top) - (face == nil ? 0 : Self.face.height * scale)))
        center = CGPoint(x: (box.left + box.right) / 2, y: (box.top + bottom) / 2)
        spot = CGPoint(x: room.midX, y: room.midY)
        self.scale = scale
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
    /// `across` is how many meters the free part shows at least.
    init?(_ lines: [[DayJournal.Point]], in size: CGSize, free: CGRect, face: DayJournal.Point? = nil, across: CGFloat = RouteFit.route) {
        let points = lines.flatMap { $0 }.map { MKMapPoint($0.coordinate) }
        guard let first = points.first else { return nil }
        self.init(points.map { CGPoint(x: $0.x, y: $0.y) }, in: size, free: free, face: face.map { MKMapPoint($0.coordinate) }.map { CGPoint(x: $0.x, y: $0.y) },
                  nearest: across / max(1, free.width) * MKMapPointsPerMeterAtLatitude(first.coordinate.latitude))
    }

    /// One row of a day: the way of a journey, or the place of a visit in the middle.
    init?(_ row: DayList.Row, in size: CGSize, free: CGRect, face: DayJournal.Point? = nil) {
        if let point = row.point { self.init([[point]], in: size, free: free, across: Self.visit) } else { self.init(row.lines, in: size, free: free, face: face) }
    }

    /// The whole day, with the places where nobody went anywhere.
    init?(_ list: DayList, in size: CGSize, free: CGRect, face: DayJournal.Point? = nil) {
        let isQuiet = list.isQuiet && list.rows.filter { $0.sort == .visit }.count == 1
        self.init(list.rows.reversed().flatMap { row in row.point.map { [[$0]] } ?? row.lines }, in: size, free: free,
                  face: isQuiet ? nil : face, across: isQuiet ? Self.quiet : Self.route)
    }

    func place(_ point: DayJournal.Point) -> CGPoint {
        let there = MKMapPoint(point.coordinate)
        let away = there.x - center.x
        return place(CGPoint(x: away > Self.world / 2 ? there.x - Self.world : away < -Self.world / 2 ? there.x + Self.world : there.x, y: there.y))
    }

    /// For the map that is already there, which is told where to put a place and how far away to stand.
    func target(number: Int = 0, glides: Bool = true) -> MapTarget {
        let place = MKMapPoint(x: center.x, y: center.y), meters = scale / MKMapPointsPerMeterAtLatitude(place.coordinate.latitude)
        return MapTarget(place: place, fit: MapFit(spot: spot, spread: meters / MapTarget.scale), number: number, glides: glides)
    }
}
