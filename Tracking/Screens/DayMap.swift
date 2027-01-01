import MapKit
import os
import SwiftUI
import UIKit

/// Where one day went, for the map: every way, a ring for every visit, and where the face is.
struct MapDay: Equatable {
    struct Way: Equatable {
        let leg: Int
        let way: DayLine.Way
        let points: [DayJournal.Point]
    }

    struct Ring: Equatable {
        let leg: Int
        let point: DayJournal.Point
    }

    let color: PersonColor
    /// From the morning on. What came later lies on top.
    private(set) var ways: [Way] = []
    private(set) var rings: [Ring] = []
    /// Where they are, or the last place of a day that is over.
    private(set) var face: DayJournal.Point?
    /// Nobody knows whether they are still there.
    let isOld: Bool

    init(_ list: DayList, person: Person, isToday: Bool, isOld: Bool) {
        color = person.color
        self.isOld = isOld
        for row in list.rows.reversed() {
            ways += row.lines.filter { $0.count > 1 }.map { Way(leg: row.leg, way: row.way, points: $0) }
            if let point = row.point { rings.append(Ring(leg: row.leg, point: point)) }
        }
        let last = list.rows.first { $0.sort != .missing }
        face = isToday && !list.isEmpty && person.sharing != .paused ? person.position?.point : last?.point ?? last?.lines.last?.last
    }

    /// On a journey it is in the middle of the way. Nil during missing time, when nobody knows.
    func face(on leg: Int?) -> DayJournal.Point? {
        guard let leg else { return face }
        if let ring = rings.first(where: { $0.leg == leg }) { return ring.point }
        return Self.middle(ways.filter { $0.leg == leg }.map(\.points))
    }

    /// Halfway along lines that follow each other.
    static func middle(_ lines: [[DayJournal.Point]]) -> DayJournal.Point? {
        let steps = lines.flatMap { zip($0, $0.dropFirst()) }.map { (from: $0.0, to: $0.1, meters: $0.0.meters(to: $0.1)) }
        var left = steps.reduce(0) { $0 + $1.meters } / 2
        for step in steps {
            if step.meters >= left, step.meters > 0 {
                let part = left / step.meters
                return DayJournal.Point(latitude: step.from.latitude + (step.to.latitude - step.from.latitude) * part,
                                        longitude: step.from.longitude + (step.to.longitude - step.from.longitude) * part)
            }
            left -= step.meters
        }
        return lines.first?.first
    }

    /// The leg a finger on the map means: the ring under it, or the newest line not farther away than `reach`, in the map's points.
    func leg(at place: MKMapPoint, reach: Double) -> Int? {
        let near = rings.map { (leg: $0.leg, away: MKMapPoint($0.point.coordinate).away(place)) }.filter { $0.away <= reach / 2 }
        if let ring = near.min(by: { ($0.away, -$0.leg) < ($1.away, -$1.leg) }) { return ring.leg }
        return ways.last { way in
            let points = way.points.map { MKMapPoint($0.coordinate) }
            return zip(points, points.dropFirst()).contains { place.away(from: $0, to: $1) <= reach }
        }?.leg
    }
}

private extension MKMapPoint {
    func away(_ other: MKMapPoint) -> Double { hypot(x - other.x, y - other.y) }

    /// From the nearest point of a straight line.
    func away(from a: MKMapPoint, to b: MKMapPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        let part = length > 0 ? min(1, max(0, ((x - a.x) * dx + (y - a.y) * dy) / length)) : 0
        return hypot(a.x + dx * part - x, a.y + dy * part - y)
    }
}

/// What one end of a leg is called, and where its words go beside the ring.
struct MapName: Equatable {
    let point: DayJournal.Point
    let text: String
    let size: CGSize
    /// From the ring to the middle of the words.
    let offset: CGSize
    let scale: CGFloat
}

extension DayDetail {
    /// The names of both ends of a leg, above or below their rings: whichever is free of the way, the face and the other name.
    @MainActor
    func names(_ leg: Int?, stage: Stage, isWhole: Bool) -> [MapName] {
        guard let leg, let row = list.row(leg: leg), let fit = fit(leg, stage: stage, isWhole: isWhole) else { return [] }
        let ends = row.sort == .visit ? [row] : [leg - 1, leg + 1].compactMap { list.row(leg: $0) }
        let way = map.ways.filter { $0.leg == leg }.flatMap { zip($0.points, $0.points.dropFirst()) }.flatMap { a, b -> [CGPoint] in
            let from = fit.place(a), to = fit.place(b), steps = max(1, Int(hypot(to.x - from.x, to.y - from.y) / 6))
            return (0...steps).map { CGPoint(x: from.x + (to.x - from.x) * CGFloat($0) / CGFloat(steps), y: from.y + (to.y - from.y) * CGFloat($0) / CGFloat(steps)) }
        }
        var taken = [CGRect(x: 0, y: 0, width: 16 + Stage.control, height: stage.controls + Stage.control)]
        if let face = map.face(on: leg).map(fit.place) { taken.append(CGRect(x: face.x - 22, y: face.y - 52, width: 44, height: 52)) }
        var names: [MapName] = []
        for end in ends {
            guard let point = end.point, let text = end.place?.name else { continue }
            let size = MapNameView.size(text, scale: plan.scale), ring = fit.place(point), away = 15 + size.height / 2
            let x = min(stage.size.width - 16 - size.width / 2, max(16 + size.width / 2, ring.x))
            func box(_ side: CGFloat) -> CGRect { CGRect(x: x - size.width / 2, y: ring.y + side * away - size.height / 2, width: size.width, height: size.height) }
            func cost(_ box: CGRect) -> Int { way.count { box.insetBy(dx: -2, dy: -1).contains($0) } + 50 * taken.count { $0.intersects(box) } }
            let side: CGFloat = cost(box(1)) <= cost(box(-1)) ? 1 : -1
            taken.append(box(side))
            names.append(MapName(point: point, text: text, size: size, offset: CGSize(width: x - ring.x, height: side * away), scale: plan.scale))
        }
        return names
    }
}

// MARK: Drawing it

/// The whole day as one thing on the map, so that a leg can come to the front without anything being put on it again.
final class DayOverlay: NSObject, MKOverlay {
    let day: MapDay
    let boundingMapRect: MKMapRect
    var coordinate: CLLocationCoordinate2D { MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate }

    init?(_ day: MapDay, unit: Double) {
        let points = day.ways.flatMap(\.points) + day.rings.map(\.point)
        guard !points.isEmpty else { return nil }
        self.day = day
        // Room for the lines and rings, also from much farther away.
        boundingMapRect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize())) }.insetBy(dx: -60 * unit, dy: -60 * unit)
    }
}

/// Draws the day's lines and rings as wide as everywhere else, and as far as the day has got while it opens.
final class DayRenderer: MKOverlayRenderer {
    private struct Line {
        let leg: Int
        let pen: DayPen
        let points: [CGPoint]
        /// Where it begins and ends on the way of the whole day, from 0 to 1.
        let from: Double
        let to: Double
    }

    private struct Look: Equatable {
        /// Map points for one point of the screen.
        var unit: Double
        var leg: Int?
        var progress: Double
    }

    private let lines: [Line]
    private let rings: [(leg: Int, point: CGPoint, at: Double)]
    private let ink: CGColor, mid: CGColor
    /// Apple draws on other threads.
    private let look: OSAllocatedUnfairLock<Look>
    private var clock: CADisplayLink?
    private var began: CFTimeInterval = 0

    init(_ overlay: DayOverlay, unit: Double, leg: Int?, progress: Double) {
        let corner = overlay.boundingMapRect.origin, day = overlay.day
        func place(_ point: DayJournal.Point) -> CGPoint {
            let there = MKMapPoint(point.coordinate)
            return CGPoint(x: there.x - corner.x, y: there.y - corner.y)
        }
        let all = day.ways.map { way in way.points.map(place) }
        let lengths = all.map { points in zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }, whole = max(1, lengths.reduce(0, +))
        var done = 0.0, lines: [Line] = []
        for (index, way) in day.ways.enumerated() {
            let next = done + lengths[index] / whole
            lines.append(Line(leg: way.leg, pen: .full(way.way), points: all[index], from: done, to: next))
            done = next
        }
        self.lines = lines
        rings = day.rings.map { ring in (ring.leg, place(ring.point), lines.last { $0.leg < ring.leg }?.to ?? 0) }
        ink = UIColor(day.color.ink).cgColor
        mid = UIColor(day.color.mid).cgColor
        look = OSAllocatedUnfairLock(initialState: Look(unit: unit, leg: leg, progress: progress))
        super.init(overlay: overlay)
    }

    private func change(_ change: @Sendable (inout Look) -> Void) {
        let isNew = look.withLock { look in
            let old = look
            change(&look)
            return look != old
        }
        if isNew { setNeedsDisplay() }
    }

    func use(_ unit: Double) { change { if abs(unit / $0.unit - 1) > 0.02 { $0.unit = unit } } }
    func choose(_ leg: Int?) { change { $0.leg = leg } }

    /// From the oldest minute to the newest, the rings as the line gets to them.
    func grow(after delay: Double) {
        guard clock == nil else { return }
        began = CACurrentMediaTime() + delay
        let clock = CADisplayLink(target: self, selector: #selector(tick))
        clock.add(to: .main, forMode: .common)
        self.clock = clock
    }

    func stop() {
        clock?.invalidate()
        clock = nil
    }

    @objc private func tick() {
        let part = min(1, max(0, (CACurrentMediaTime() - began) / 0.5)), eased = part * part * (3 - 2 * part)
        change { $0.progress = eased }
        if part >= 1 { stop() }
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let look = look.withLock { $0 }, unit = CGFloat(look.unit)
        func stroke(_ line: Line, _ color: CGColor?, _ width: CGFloat) {
            guard look.progress > line.from, let path = path(line, to: look.progress) else { return }
            context.addPath(path)
            context.setStrokeColor(color ?? CGColor(gray: 1, alpha: 1))
            context.setLineWidth(width * unit)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            if color != nil, let dash = line.pen.dash { context.setLineDash(phase: 0, lengths: [max(0.01, dash.on) * unit, dash.off * unit]) } else { context.setLineDash(phase: 0, lengths: []) }
            context.strokePath()
        }
        func ring(_ point: CGPoint, _ color: CGColor, _ radius: CGFloat, _ width: CGFloat) {
            let circle = CGRect(x: point.x - radius * unit, y: point.y - radius * unit, width: 2 * radius * unit, height: 2 * radius * unit)
            context.setLineDash(phase: 0, lengths: [])
            context.setFillColor(gray: 1, alpha: 1)
            context.fillEllipse(in: circle)
            context.setStrokeColor(color)
            context.setLineWidth(width * unit)
            context.strokeEllipse(in: circle)
        }
        let chosen = lines.filter { $0.leg == look.leg }, others = lines.filter { $0.leg != look.leg }, isWhole = look.leg == nil
        for line in others { stroke(line, nil, 10) }
        for line in others { stroke(line, isWhole ? ink : mid, line.pen.width) }
        /// The places a chosen leg is between belong to it.
        func isBright(_ leg: Int) -> Bool { look.leg.map { abs(leg - $0) <= (chosen.isEmpty ? 0 : 1) } ?? true }
        for one in rings where !isBright(one.leg) { ring(one.point, mid, 5, 2.5) }
        for line in chosen { stroke(line, nil, 10) }
        for line in chosen { stroke(line, ink, line.pen.width) }
        for one in rings where isBright(one.leg) && look.progress >= one.at { ring(one.point, ink, one.leg == look.leg ? 8 : 5, one.leg == look.leg ? 3 : 2.5) }
    }

    private func path(_ line: Line, to progress: Double) -> CGPath? {
        let path = CGMutablePath()
        guard progress < line.to else { path.addLines(between: line.points); return path }
        let whole = zip(line.points, line.points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        var left = whole * (progress - line.from) / max(1e-9, line.to - line.from), kept = [line.points[0]]
        for (a, b) in zip(line.points, line.points.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length < left else {
                let part = length > 0 ? left / length : 0
                kept.append(CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part))
                break
            }
            kept.append(b)
            left -= length
        }
        path.addLines(between: kept)
        return path
    }
}

/// The name of a place beside its ring, readable on any street.
final class MapNamePin: NSObject, MKAnnotation {
    let name: MapName
    var coordinate: CLLocationCoordinate2D { name.point.coordinate }

    init(_ name: MapName) { self.name = name }
}

final class MapNameView: MKAnnotationView {
    private static let edge: CGFloat = 3

    init(_ pin: MapNamePin) {
        super.init(annotation: pin, reuseIdentifier: nil)
        let name = pin.name
        frame.size = CGSize(width: name.size.width + 2 * Self.edge, height: name.size.height + 2 * Self.edge)
        centerOffset = CGPoint(x: name.offset.width, y: name.offset.height)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        displayPriority = .required
        collisionMode = .none
        zPriority = .min
        isAccessibilityElement = false
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func size(_ text: String, scale: CGFloat) -> CGSize {
        let size = (text as NSString).boundingRect(with: CGSize(width: 150, height: CGFloat.greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: attributes(scale), context: nil).size
        return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    private static func attributes(_ scale: CGFloat, _ alignment: NSTextAlignment = .center) -> [NSAttributedString.Key: Any] {
        let lines = NSMutableParagraphStyle()
        lines.minimumLineHeight = 18 * scale
        lines.maximumLineHeight = 18 * scale
        lines.alignment = alignment
        return [.font: Inter.font(13 * scale, 600), .paragraphStyle: lines, .foregroundColor: UIColor(Color.ink)]
    }

    override func draw(_ rect: CGRect) {
        guard let name = (annotation as? MapNamePin)?.name, let context = UIGraphicsGetCurrentContext() else { return }
        let inside = bounds.insetBy(dx: Self.edge, dy: Self.edge), aside = name.offset.width
        // A name that the edge of the screen pushed aside lines up with that edge.
        let attributes = Self.attributes(name.scale, abs(aside) < 1 ? .center : aside > 0 ? .left : .right)
        // The edge first and the letters over it, or it would eat into them.
        context.setLineWidth(2 * Self.edge)
        context.setLineJoin(.round)
        context.setTextDrawingMode(.stroke)
        var white = attributes
        white[.foregroundColor] = UIColor.white
        white[.strokeColor] = UIColor.white
        white[.strokeWidth] = 2 * Self.edge / (13 * name.scale) * 100
        (name.text as NSString).draw(with: inside, options: .usesLineFragmentOrigin, attributes: white, context: nil)
        context.setTextDrawingMode(.fill)
        (name.text as NSString).draw(with: inside, options: .usesLineFragmentOrigin, attributes: attributes, context: nil)
    }
}
