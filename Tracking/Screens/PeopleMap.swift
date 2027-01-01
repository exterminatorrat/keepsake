import MapKit
import os
import SwiftUI
import UIKit

/// Someone on the map.
struct MapMark: Identifiable, Equatable {
    let person: Person
    let point: DayJournal.Point
    let isLive: Bool
    let size: MapPin.Size

    var id: Person.ID { person.id }
    /// What they are doing, while that is known to be true now.
    fileprivate var badge: Badge? {
        if isLive { return Badge(person.movement) }
        // An empty phone explains why there is no news.
        return size == .chosen && (person.batteryPercent ?? 100) < 10 ? .lowBattery : nil
    }
}

/// A place to show, and where on screen it goes. Only a new `number` moves the map.
struct MapTarget {
    let place: MKMapPoint
    var fit: MapFit
    var number = 0
    var glides = true
    /// Moves without coming closer or going away.
    var keepsZoom = false
    /// How long an even move takes. Nil is the spring of everything else.
    var pace: Double?

    /// Meters shown by one point of the design's maps.
    static let scale: CGFloat = 1.92

    /// Where a pin points to when its face is in the middle of what the controls and the panel at its usual height leave free.
    static func tip(_ size: MapPin.Size, _ stage: Stage) -> CGPoint {
        CGPoint(x: middle(stage).x, y: middle(stage).y + size.rise)
    }

    private static func middle(_ stage: Stage) -> CGPoint {
        CGPoint(x: stage.size.width / 2, y: (stage.controls + Stage.control + stage.home.middle) / 2)
    }

    /// Someone in the middle of what their panel leaves free, as near as the map already was.
    static func person(_ point: DayJournal.Point, others: [DayJournal.Point], stage: Stage, edge: CGFloat) -> MapTarget {
        var fit = MapTarget.around(point, others: others, stage: stage).fit
        // A little higher than the middle, because the pointer hangs below the face.
        fit.spot = CGPoint(x: stage.size.width / 2, y: (stage.controls + Stage.control + edge) / 2 - 27 + MapPin.Size.chosen.rise)
        return MapTarget(place: MKMapPoint(point.coordinate), fit: fit, keepsZoom: true)
    }

    /// Everyone near the person in view, between the controls and the panel at its usual height.
    static func around(_ point: DayJournal.Point, others: [DayJournal.Point], stage: Stage) -> MapTarget {
        let place = MKMapPoint(point.coordinate), size = stage.pin
        var fit = MapFit.around(pin(point, from: place, size: size), others: others.map { pin($0, from: place, size: size) }, spot: middle(stage), room: room(stage))
        fit.spot.y += size.rise
        return MapTarget(place: place, fit: fit)
    }

    /// How many of these people can be seen from here without anything over them.
    func clear(_ points: [DayJournal.Point], stage: Stage) -> Int {
        var fit = fit
        fit.spot.y -= stage.pin.rise
        return fit.clear(points.map { Self.pin($0, from: place, size: stage.pin) }, in: Self.room(stage))
    }

    /// Someone's whole pin, from its circle to its tip, with room for a badge that may come.
    static func pin(_ point: DayJournal.Point, from place: MKMapPoint, size: MapPin.Size = .usual) -> MapFit.Pin {
        let there = MKMapPoint(point.coordinate), unit = MKMapPointsPerMeterAtLatitude(place.coordinate.latitude) * scale
        return MapFit.Pin(offset: CGSize(width: (there.x - place.x) / unit, height: (there.y - place.y) / unit),
                          radius: size.rawValue / 2, below: size.rise, right: size.reach)
    }

    /// What the controls and the panel at its usual height leave free.
    private static func room(_ stage: Stage) -> MapFit.Room {
        let top = stage.controls + Stage.control + 8, sheet = stage.home.middle, buttons = MapButtons.both(sheet, width: stage.size.width)
        return MapFit.Room(free: CGRect(x: 16, y: top, width: stage.size.width - 32, height: sheet - 16 - top), taken: [buttons.insetBy(dx: -8, dy: -8)])
    }

    /// Everything that stands over the map while someone is open. Small faces make way for it.
    static func covers(_ stage: Stage, edge: CGFloat, name: CGFloat) -> [CGRect] {
        [CGRect(x: 0, y: 0, width: stage.size.width, height: stage.controls),
         CGRect(x: 16, y: stage.controls, width: Stage.control, height: Stage.control),
         CGRect(x: (stage.size.width - name) / 2, y: stage.controls, width: name, height: Stage.control),
         MapButtons.both(edge, width: stage.size.width)]
    }
}

/// The way someone is on right now, drawn like it is everywhere else.
struct MapRoute: Equatable {
    let way: DayLine.Way
    let lines: [[DayJournal.Point]]
    let color: PersonColor
}

/// Someone's whole day on the map, and the leg of it that is chosen.
struct MapDayLook: Equatable {
    let day: MapDay
    let leg: Int?
    let names: [MapName]
}

/// What someone did with the map by hand, and how far away it stands.
@MainActor final class MapHand {
    /// Since the map was last sent somewhere.
    var hasMoved = false
    /// As `MapFit` counts it.
    var spread: CGFloat?
}

/// Apple's map with people on it. Its size and margins never change, so nothing but a new target moves it.
struct PeopleMap: UIViewRepresentable {
    let marks: [MapMark]
    let route: MapRoute?
    var day: MapDayLook?
    /// What VoiceOver calls the whole map, when it is about one thing.
    var title: String?
    let target: MapTarget?
    let look: MapLook
    let scene: MapScene
    /// What the sheet or the card for its style covers at its lowest, which Apple's own label stays above.
    let bottom: CGFloat
    /// Room beside something that stands in the corner.
    var left: CGFloat = 6
    /// Where small faces would lie under a button or the clock.
    var covers: [CGRect] = []
    let hand: MapHand
    let select: (Person) -> Void
    /// A tap on nobody, with the leg of the day that is there.
    let tapped: (Int?) -> Void

    func makeCoordinator() -> MapDriver { MapDriver(hand: hand, scene: scene) }

    func makeUIView(context: Context) -> SteadyMap {
        let map = SteadyMap()
        map.insetsLayoutMarginsFromSafeArea = false
        // Whatever color the status bar needs, the streets stay light.
        map.overrideUserInterfaceStyle = .light
        map.layoutMargins = UIEdgeInsets(top: 0, left: left, bottom: bottom + 4, right: 6)
        map.showsCompass = false
        map.isPitchEnabled = false
        map.delegate = context.coordinator
        map.arrived = { [weak driver = context.coordinator, weak map] in if let map { driver?.arrive(map) } }
        context.coordinator.watchHands(on: map)
        update(map, context.coordinator, animated: false)
        return map
    }

    func updateUIView(_ map: SteadyMap, context: Context) {
        update(map, context.coordinator, animated: map.window != nil)
    }

    private func update(_ map: SteadyMap, _ driver: MapDriver, animated: Bool) {
        driver.select = select
        driver.tapped = tapped
        driver.covers = covers
        driver.dress(map, in: look)
        driver.show(marks, on: map, animated: animated)
        driver.show(route, on: map)
        map.isAccessibilityElement = title != nil
        map.accessibilityLabel = title
        driver.show(day, scale: target.map { MapTarget.scale * $0.fit.spread }, on: map, animated: animated)
        if let target { driver.go(to: target, on: map, animated: animated) }
    }
}

final class SteadyMap: MKMapView {
    /// The first time it has a size and a window. A camera set before that is not kept.
    var arrived: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, window != nil, let arrived else { return }
        self.arrived = nil
        arrived()
    }
}

@MainActor
final class MapDriver: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
    var select: (Person) -> Void = { _ in }
    var tapped: (Int?) -> Void = { _ in }
    var covers: [CGRect] = []

    private let hand: MapHand
    private let scene: MapScene
    private var pins: [Person.ID: PersonPin] = [:]
    private var circles: [Person.ID: MKCircle] = [:]
    private var route: MapRoute?
    private var lines: [RouteLine] = []
    private var day: (look: MapDayLook, drawing: DayRenderer?)?
    private var leaving: [DayRenderer] = []
    private var names: [MapNamePin] = []
    private let once = UITapGestureRecognizer()
    private var look: MapLook?
    private var showsPhotos = false
    /// The map as it was, over the map as it becomes.
    private var still: (view: UIView, since: Date)?
    private var shown: Int?
    private var waiting: MapTarget?
    private var lens: Lens?

    init(hand: MapHand, scene: MapScene) {
        self.hand = hand
        self.scene = scene
    }

    /// Where the camera's middle is on screen, and how many meters a point shows for each meter the camera is away.
    private struct Lens {
        let size: CGSize
        let middle: CGPoint
        let scale: CGFloat
    }

    // MARK: Camera

    func arrive(_ map: MKMapView) {
        guard let target = waiting else { return }
        waiting = nil
        look(at: target, on: map, animated: false)
    }

    func go(to target: MapTarget, on map: MKMapView, animated: Bool) {
        guard target.number != shown else { return }
        shown = target.number
        hand.hasMoved = false
        guard map.window != nil, map.bounds.width > 0 else { waiting = target; return }
        look(at: target, on: map, animated: animated)
    }

    private func look(at target: MapTarget, on map: MKMapView, animated: Bool) {
        // Before the lens is measured there is no zoom to keep.
        let seen = target.keepsZoom && self.lens?.size == map.bounds.size ? map.camera.centerCoordinateDistance : nil
        let lens = lens(of: map, near: target.place)
        let meters = seen.map { $0 * lens.scale } ?? MapTarget.scale * target.fit.spread
        let unit = MKMapPointsPerMeterAtLatitude(target.place.coordinate.latitude) * meters
        let center = MKMapPoint(x: target.place.x + unit * (lens.middle.x - target.fit.spot.x), y: target.place.y + unit * (lens.middle.y - target.fit.spot.y))
        let camera = MKMapCamera(lookingAtCenter: center.coordinate, fromDistance: meters / lens.scale, pitch: 0, heading: 0)
        // Flying across a city shows only grey tiles on the way.
        let isNear = MKMapPoint(map.camera.centerCoordinate).distance(to: center) < meters * map.bounds.height * 12
        guard animated, target.glides, isNear, !UIAccessibility.isReduceMotionEnabled else { map.setCamera(camera, animated: false); return }
        if let pace = target.pace {
            UIView.animate(withDuration: pace, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) { map.camera = camera }
        } else {
            UIView.animate(springDuration: 0.38, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) { map.camera = camera }
        }
    }

    /// Measured on the map itself, once for each size, because Apple doesn't say how margins move the middle.
    private func lens(of map: MKMapView, near place: MKMapPoint) -> Lens {
        if let lens, lens.size == map.bounds.size { return lens }
        let size = map.bounds.size
        // Apple's camera sees 30 degrees from top to bottom.
        let usual = 2 * tan(.pi / 12) / size.height
        map.setCamera(MKMapCamera(lookingAtCenter: place.coordinate, fromDistance: MapTarget.scale / usual, pitch: 0, heading: 0), animated: false)
        let middle = map.convert(place.coordinate, toPointTo: map)
        let left = MKMapPoint(map.convert(CGPoint(x: middle.x - 100, y: middle.y), toCoordinateFrom: map))
        let right = MKMapPoint(map.convert(CGPoint(x: middle.x + 100, y: middle.y), toCoordinateFrom: map))
        let meters = (right.x - left.x) / 200 / MKMapPointsPerMeterAtLatitude(place.coordinate.latitude)
        let scale = meters / map.camera.centerCoordinateDistance
        let isSound = map.bounds.contains(middle) && scale.isFinite && scale > usual * 0.5 && scale < usual * 2
        let inside = map.bounds.inset(by: map.layoutMargins)
        let lens = isSound ? Lens(size: size, middle: middle, scale: scale) : Lens(size: size, middle: CGPoint(x: inside.midX, y: inside.midY), scale: usual)
        self.lens = lens
        return lens
    }

    // MARK: Hands

    func watchHands(on map: MKMapView) {
        let twice = UITapGestureRecognizer()
        twice.numberOfTapsRequired = 2
        for touch in [UIPanGestureRecognizer(), UIPinchGestureRecognizer(), UIRotationGestureRecognizer(), twice] as [UIGestureRecognizer] {
            touch.addTarget(self, action: #selector(moved))
            touch.cancelsTouchesInView = false
            touch.delegate = self
            map.addGestureRecognizer(touch)
        }
        once.addTarget(self, action: #selector(tap))
        once.cancelsTouchesInView = false
        once.delegate = self
        once.require(toFail: twice)
        map.addGestureRecognizer(once)
    }

    @objc private func moved() { hand.hasMoved = true }
    @objc private func tap() {
        guard let map = once.view as? MKMapView, let day = day?.look.day else { return tapped(nil) }
        // Two fingertips' halves: whoever aims at a thin line is rarely on it.
        tapped(day.leg(at: MKMapPoint(map.convert(once.location(in: map), toCoordinateFrom: map)), reach: 22 * unit(map)))
    }

    /// A tap on someone is theirs.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard recognizer === once else { return true }
        var view = touch.view
        while let next = view, !(next is MKMapView) {
            if next is MKAnnotationView || next is UIControl { return false }
            view = next.superview
        }
        return true
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    // MARK: What is on it

    /// Changes what the map is drawn from and never where it is.
    func dress(_ map: MKMapView, in look: MapLook) {
        let photos = look.style.showsPhotos(from: map.camera.centerCoordinateDistance, now: showsPhotos)
        guard look != self.look || photos != showsPhotos else { return }
        let old = self.look
        self.look = look
        // Choosing Automatic while it would show the same changes nothing to see.
        if let old, photos == showsPhotos, look.traffic == old.traffic, look.places == old.places { return }
        showsPhotos = photos
        if old != nil { keepStill(map) }
        map.preferredConfiguration = look.configuration(photos: photos)
        if still == nil { Task { scene.turn(dark: photos) } }
    }

    private func keepStill(_ map: MKMapView) {
        still?.view.removeFromSuperview()
        still = nil
        guard map.window != nil, let view = map.snapshotView(afterScreenUpdates: false) else { return }
        view.isUserInteractionEnabled = false
        map.addSubview(view)
        let since = Date.now
        still = (view, since)
        // Without a connection the new map may never be finished.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if let self, still?.since == since { uncover() }
        }
    }

    private func uncover(after delay: Double = 0) {
        guard let view = still?.view else { return }
        still = nil
        UIView.animate(withDuration: 0.25, delay: delay, options: [.curveEaseInOut, .allowUserInteraction]) { view.alpha = 0 } completion: { _ in view.removeFromSuperview() }
        scene.turn(dark: showsPhotos)
    }

    func mapViewDidFinishRenderingMap(_ map: MKMapView, fullyRendered: Bool) {
        // The first word can still be about the old map.
        guard let still, Date.now.timeIntervalSince(still.since) > 0.1 else { return }
        uncover()
    }

    func mapView(_ map: MKMapView, regionWillChangeAnimated animated: Bool) {
        // A picture can't move along.
        guard let view = still?.view else { return }
        still = nil
        view.removeFromSuperview()
        scene.turn(dark: showsPhotos)
    }

    func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) {
        // A line keeps its width on screen once the map has come to rest at another scale.
        for line in lines { (map.renderer(for: line) as? RouteRenderer)?.use(unit(map)) }
        day?.drawing?.use(unit(map))
        if let lens, lens.size == map.bounds.size { hand.spread = map.camera.centerCoordinateDistance * lens.scale / MapTarget.scale }
        guard map.window != nil, shown != nil else { return }
        if let look { dress(map, in: look) }
        makeWay(on: map)
        scene.rest(map)
    }

    func show(_ marks: [MapMark], on map: MKMapView, animated: Bool) {
        let ids = Set(marks.map(\.id))
        for (id, pin) in pins where !ids.contains(id) {
            map.removeAnnotation(pin)
            pins[id] = nil
        }
        var isResized = false
        for mark in marks {
            if let pin = pins[mark.id] {
                guard pin.mark != mark else { continue }
                let old = pin.mark
                if old.size != mark.size { isResized = true }
                pin.mark = mark
                if old.point != mark.point {
                    // From one leg of a day to another a face is gone here and back there. It never slides across the town.
                    if animated, old.size == .day, mark.size == .day, old.point.meters(to: mark.point) > 30 { jump(pin, to: mark.point, on: map) }
                    else if animated { UIView.animate(withDuration: 0.6, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) { pin.coordinate = mark.point.coordinate } }
                    else { pin.coordinate = mark.point.coordinate }
                }
                if let view = map.view(for: pin) as? PersonPinView { view.show(mark, animated: animated) }
            } else {
                let pin = PersonPin(mark)
                pins[mark.id] = pin
                map.addAnnotation(pin)
            }
        }
        // When someone opens the map is about to move, and only then it is known who lies under something.
        makeWay(on: map, onlyBack: isResized)
        circle(marks, on: map)
    }

    /// Small faces fade out where a button or the clock would lie over them, and come back anywhere else.
    private func makeWay(on map: MKMapView, onlyBack: Bool = false) {
        for pin in pins.values where pin.mark.size != .day {
            guard let view = map.view(for: pin) else { continue }
            let size = pin.mark.size, tip = map.convert(pin.coordinate, toPointTo: map)
            // Only touching a button is not lying under it.
            let face = CGRect(x: tip.x - size.rawValue / 2, y: tip.y - size.rise - size.rawValue / 2, width: size.rawValue, height: size.rawValue).insetBy(dx: 4, dy: 4)
            let isCovered = size == .others && covers.contains { $0.intersects(face) }, alpha: CGFloat = isCovered ? 0 : 1
            if view.alpha == alpha || isCovered && onlyBack { continue }
            UIView.animate(withDuration: isCovered ? 0.12 : 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) { view.alpha = alpha }
        }
    }

    private func jump(_ pin: PersonPin, to point: DayJournal.Point, on map: MKMapView) {
        guard let view = map.view(for: pin) else { pin.coordinate = point.coordinate; return }
        UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) { view.alpha = 0 } completion: { _ in
            pin.coordinate = pin.mark.point.coordinate
            UIView.animate(withDuration: 0.12, delay: 0, options: .curveEaseOut) { view.alpha = 1 }
        }
    }

    // MARK: A whole day

    /// `scale` is how many meters a point will show once the map has arrived, which is how wide the lines are drawn from the start.
    func show(_ new: MapDayLook?, scale: CGFloat?, on map: MKMapView, animated: Bool) {
        guard new != day?.look else { return }
        let old = day
        name(new?.names ?? [], on: map, animated: animated)
        guard let new else {
            day = nil
            if let old { leave(old.drawing, on: map, animated: animated) }
            return
        }
        if let old, old.look.day == new.day {
            old.drawing?.choose(new.leg)
            day = (new, old.drawing)
            return
        }
        let unit = scale.map { Double($0) * MKMapPointsPerMeterAtLatitude(map.centerCoordinate.latitude) } ?? unit(map)
        // The same day with a little more in it just goes on.
        let isLonger = old.map { $0.look.day.rings.first == new.day.rings.first } ?? false
        let grows = animated && !isLonger && !UIAccessibility.isReduceMotionEnabled
        let drawing = DayOverlay(new.day, unit: unit).map { DayRenderer($0, unit: unit, leg: new.leg, progress: grows ? 0 : 1) }
        day = (new, drawing)
        if let drawing {
            map.addOverlay(drawing.overlay, level: .aboveRoads)
            if grows { drawing.grow(after: 0.12) }
        }
        if let old { leave(old.drawing, on: map, animated: animated, isCovered: isLonger) }
    }

    /// Fades a day that is closed, or waits until the one that takes its place has been drawn.
    private func leave(_ drawing: DayRenderer?, on map: MKMapView, animated: Bool, isCovered: Bool = false) {
        guard let drawing else { return }
        drawing.stop()
        guard animated else { map.removeOverlay(drawing.overlay); return }
        leaving.append(drawing)
        Task {
            // Apple fades no line by itself.
            for step in 1...6 {
                try? await Task.sleep(for: .milliseconds(isCovered ? 60 : 25))
                if !isCovered { drawing.alpha = 1 - CGFloat(step) / 6 }
            }
            map.removeOverlay(drawing.overlay)
            leaving.removeAll { $0 === drawing }
        }
    }

    private func name(_ new: [MapName], on map: MKMapView, animated: Bool) {
        guard new != names.map(\.name) else { return }
        let old = names
        names = new.map(MapNamePin.init)
        for pin in old {
            guard animated, let view = map.view(for: pin) else { map.removeAnnotation(pin); continue }
            UIView.animate(withDuration: 0.1) { view.alpha = 0 } completion: { _ in map.removeAnnotation(pin) }
        }
        map.addAnnotations(names)
        for pin in names where animated {
            guard let view = map.view(for: pin) else { continue }
            view.alpha = 0
            UIView.animate(withDuration: 0.15, delay: 0.1) { view.alpha = 1 }
        }
    }

    func show(_ route: MapRoute?, on map: MKMapView) {
        guard route != self.route else { return }
        self.route = route
        let old = lines
        lines = (route?.lines ?? []).filter { $0.count > 1 }.map { RouteLine($0.map { MKMapPoint($0.coordinate) }, unit: unit(map)) }
        map.addOverlays(lines, level: .aboveRoads)
        map.removeOverlays(old)
    }

    /// How many of Apple's map points one point of the screen shows.
    private func unit(_ map: MKMapView) -> Double { map.visibleMapRect.width / max(1, map.bounds.width) }

    /// How far off a place that is no longer live may be.
    private func circle(_ marks: [MapMark], on map: MKMapView) {
        var wanted: [Person.ID: MKCircle] = [:]
        // Around the one you picked it only shows when it says more than the pin does.
        for mark in marks where !mark.isLive && mark.size != .day && (mark.size != .chosen || (mark.person.position?.accuracy ?? 0) > 60) {
            let radius = max(40, mark.person.position?.accuracy ?? 0), center = mark.point.coordinate
            if let old = circles[mark.id], old.radius == radius, old.coordinate.latitude == center.latitude, old.coordinate.longitude == center.longitude {
                wanted[mark.id] = old
            } else {
                wanted[mark.id] = MKCircle(center: center, radius: radius)
            }
        }
        map.removeOverlays(circles.filter { wanted[$0.key] !== $0.value }.map(\.value))
        map.addOverlays(wanted.filter { circles[$0.key] !== $0.value }.map(\.value))
        circles = wanted
    }

    // MARK: Apple's questions

    func mapView(_ map: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        if let pin = annotation as? MapNamePin { return MapNameView(pin) }
        guard let pin = annotation as? PersonPin else { return nil }
        let view = PersonPinView(annotation: pin, reuseIdentifier: nil)
        view.tapped = { [weak self, weak pin] in if let pin { self?.select(pin.mark.person) } }
        view.show(pin.mark, animated: false)
        return view
    }

    func mapView(_ map: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        if let line = overlay as? RouteLine, let route { return RouteRenderer(line, pen: .full(route.way), color: UIColor(route.color.ink), unit: unit(map)) }
        if let drawing = (leaving + [day?.drawing].compactMap { $0 }).first(where: { $0.overlay === overlay }) { return drawing }
        guard let circle = overlay as? MKCircle else { return MKOverlayRenderer(overlay: overlay) }
        let drawn = MKCircleRenderer(circle: circle)
        drawn.fillColor = UIColor(Color(hex: 0x75481A, 0.12))
        drawn.strokeColor = UIColor(Color(hex: 0x75481A, 0.4))
        drawn.lineWidth = 1
        return drawn
    }

    /// A tap already did what it does.
    func mapView(_ map: MKMapView, didSelect annotation: any MKAnnotation) { map.deselectAnnotation(annotation, animated: false) }
}

/// The way someone is on, from where they set out to where they are.
private final class RouteLine: NSObject, MKOverlay {
    let points: [MKMapPoint]
    let boundingMapRect: MKMapRect
    var coordinate: CLLocationCoordinate2D { MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate }

    init(_ points: [MKMapPoint], unit: Double) {
        self.points = points
        // Room for the width of the line, also from farther away.
        boundingMapRect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize())) }.insetBy(dx: -40 * unit, dy: -40 * unit)
    }
}

/// Draws a line exactly as wide as everywhere else. Apple's own gets up to twice as wide between two scales of the map.
private final class RouteRenderer: MKOverlayRenderer {
    private let path: CGPath
    private let pen: DayPen
    private let color: CGColor
    /// Map points for one point of the screen. Apple draws on other threads.
    private let unit: OSAllocatedUnfairLock<Double>

    init(_ line: RouteLine, pen: DayPen, color: UIColor, unit: Double) {
        // The same origin as the renderer's own points.
        let corner = line.boundingMapRect.origin, path = CGMutablePath()
        path.addLines(between: line.points.map { CGPoint(x: $0.x - corner.x, y: $0.y - corner.y) })
        (self.path, self.pen, self.color) = (path, pen, color.cgColor)
        self.unit = OSAllocatedUnfairLock(initialState: unit)
        super.init(overlay: line)
    }

    func use(_ new: Double) {
        let hasChanged = unit.withLock { old in
            guard abs(new / old - 1) > 0.02 else { return false }
            old = new
            return true
        }
        if hasChanged { setNeedsDisplay() }
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let unit = CGFloat(unit.withLock { $0 })
        context.addPath(path)
        context.setStrokeColor(color)
        context.setLineWidth(pen.width * unit)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        if let dash = pen.dash { context.setLineDash(phase: 0, lengths: [max(0.01, dash.on) * unit, dash.off * unit]) }
        context.strokePath()
    }
}

private final class PersonPin: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var mark: MapMark

    init(_ mark: MapMark) {
        self.mark = mark
        coordinate = mark.point.coordinate
    }
}

/// Holds someone's pin on the map, and answers a tap at once.
private final class PersonPinView: MKAnnotationView {
    var tapped: () -> Void = {}
    private let host = UIHostingController(rootView: PinPicture(look: nil))
    private var drawn: PinPicture.Look?
    /// How it looked a moment ago, fading over how it looks now.
    private var former: UIView?

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        // The lower edge's middle is the place itself.
        frame.size = CGSize(width: 56, height: 64)
        centerOffset = CGPoint(x: 0, y: -32)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        // Has room for every size and its shadow, so a pin can grow without a new layout, and grows from its tip.
        host.view.bounds = CGRect(origin: .zero, size: PinPicture.size)
        host.view.layer.anchorPoint = CGPoint(x: 0.5, y: PinPicture.tip / PinPicture.size.height)
        host.view.layer.position = CGPoint(x: 28, y: 64)
        addSubview(host.view)
        canShowCallout = false
        displayPriority = .required
        collisionMode = .none
        isAccessibilityElement = true
        accessibilityTraits = .button
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The picture is drawn once in its new size, and grows or shrinks to it on the system's animation server.
    func show(_ mark: MapMark, animated: Bool) {
        let look = PinPicture.Look(likeness: mark.person.likeness, size: mark.size, isLive: mark.isLive, badge: mark.badge), old = drawn
        let grows = animated && old != nil && old?.size != look.size && !UIAccessibility.isReduceMotionEnabled
        former?.removeFromSuperview()
        former = grows ? host.view.snapshotView(afterScreenUpdates: false) : nil
        if look != old {
            drawn = look
            host.rootView = PinPicture(look: look)
        }
        if grows, let old {
            let scale = old.size.rawValue / look.size.rawValue
            host.view.transform = CGAffineTransform(scaleX: scale, y: scale)
            let former = former
            if let former {
                // Ring and badge differ from size to size, so they change over while both grow as one.
                former.isUserInteractionEnabled = false
                former.bounds = host.view.bounds
                former.layer.anchorPoint = host.view.layer.anchorPoint
                former.layer.position = host.view.layer.position
                addSubview(former)
                UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { former.alpha = 0 } completion: { _ in former.removeFromSuperview() }
            }
            UIView.animate(springDuration: 0.38, bounce: 0.12, options: .allowUserInteraction) {
                self.host.view.transform = .identity
                former?.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
            }
        }
        zPriority = mark.size == .chosen || mark.size == .day ? .max : .defaultUnselected
        accessibilityLabel = "\(mark.person.name), \(mark.isLive ? "live" : "last known location")"
    }

    /// The face answers, never less than 44 wide.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let size = drawn?.size ?? .usual
        let reach = max(44, size.rawValue) / 2
        return hypot(point.x - 28, point.y - (64 - size.rise)) <= reach
    }

    @objc private func tap() { tapped() }

    override func accessibilityActivate() -> Bool {
        tapped()
        return true
    }

    private func press(_ isDown: Bool) {
        let scale = isDown && !UIAccessibility.isReduceMotionEnabled ? 0.94 : 1
        UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.host.view.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        press(true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        press(false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        press(false)
    }
}

private struct PinPicture: View {
    struct Look: Equatable {
        let likeness: Likeness
        let size: MapPin.Size
        let isLive: Bool
        let badge: Badge?
    }

    static let size = CGSize(width: 120, height: 130)
    /// How far down the tip is.
    static let tip: CGFloat = 110
    let look: Look?

    var body: some View {
        if let look {
            MapPin(likeness: look.likeness, size: look.size, isLive: look.isLive, badge: look.badge)
                .frame(width: Self.size.width, height: Self.tip, alignment: .bottom)
                .frame(height: Self.size.height, alignment: .top)
                .transaction { $0.animation = nil }
        }
    }
}
