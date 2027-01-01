import MapKit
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
    fileprivate var badge: Badge? { isLive ? Badge(person.movement) : nil }
}

/// A place to show, and where on screen it goes. Only a new `number` moves the map.
struct MapTarget {
    let place: MKMapPoint
    let fit: MapFit
    var number = 0
    var glides = true

    /// Meters shown by one point of the design's maps.
    static let scale: CGFloat = 1.92

    /// Where a pin points to when its face is in the middle of what the controls and the panel at its usual height leave free.
    static func tip(_ size: MapPin.Size, _ stage: Stage) -> CGPoint {
        CGPoint(x: middle(stage).x, y: middle(stage).y + size.rise)
    }

    private static func middle(_ stage: Stage) -> CGPoint {
        CGPoint(x: stage.size.width / 2, y: (stage.controls + Stage.control + stage.home.middle) / 2)
    }

    /// Everyone near the person in view, between the controls and the panel at its usual height.
    static func around(_ point: DayJournal.Point, others: [DayJournal.Point], stage: Stage, isOne: Bool) -> MapTarget {
        let place = MKMapPoint(point.coordinate)
        let sheet = stage.home.middle
        let unit = MKMapPointsPerMeterAtLatitude(place.coordinate.latitude) * scale
        let size = isOne ? MapPin.Size.chosen : .usual, other = isOne ? MapPin.Size.others : .usual
        let around = others.map { point in
            let there = MKMapPoint(point.coordinate)
            // Faces are fitted, and each stands above its place on its own pointer.
            let lift = size.rise - other.rise
            return MapFit.Pin(offset: CGSize(width: (there.x - place.x) / unit, height: (there.y - place.y) / unit + lift), radius: other.rawValue / 2)
        }
        let top = stage.controls + Stage.control + 4, buttons = Stage.control * 2 + MapButtons.gap * 2
        var fit = MapFit.around(.init(radius: size.rawValue / 2, below: size.rise), others: around, spot: middle(stage), room: MapFit.Room(
            free: CGRect(x: 8, y: top, width: stage.size.width - 16, height: sheet - 4 - top),
            taken: [CGRect(x: stage.size.width - 20 - Stage.control, y: sheet - buttons - 4, width: Stage.control + 8, height: buttons)]
        ))
        fit.spot.y += size.rise
        return MapTarget(place: place, fit: fit)
    }
}

/// Whether someone has moved the map by hand since it was last sent somewhere.
@MainActor final class MapHand { var hasMoved = false }

/// Apple's map with people on it. Its size and margins never change, so nothing but a new target moves it.
struct PeopleMap: UIViewRepresentable {
    let marks: [MapMark]
    let target: MapTarget?
    let look: MapLook
    let scene: MapScene
    /// What the sheet or the card for its style covers at its lowest, which Apple's own label stays above.
    let bottom: CGFloat
    let hand: MapHand
    let select: (Person) -> Void

    func makeCoordinator() -> MapDriver { MapDriver(hand: hand, scene: scene) }

    func makeUIView(context: Context) -> SteadyMap {
        let map = SteadyMap()
        map.insetsLayoutMarginsFromSafeArea = false
        // Whatever color the status bar needs, the streets stay light.
        map.overrideUserInterfaceStyle = .light
        map.layoutMargins = UIEdgeInsets(top: 0, left: 6, bottom: bottom + 4, right: 6)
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
        driver.dress(map, in: look)
        driver.show(marks, on: map, animated: animated)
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

    private let hand: MapHand
    private let scene: MapScene
    private var pins: [Person.ID: PersonPin] = [:]
    private var circles: [Person.ID: MKCircle] = [:]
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
        let lens = lens(of: map, near: target.place)
        let meters = MapTarget.scale * target.fit.spread
        let unit = MKMapPointsPerMeterAtLatitude(target.place.coordinate.latitude) * meters
        let center = MKMapPoint(x: target.place.x + unit * (lens.middle.x - target.fit.spot.x), y: target.place.y + unit * (lens.middle.y - target.fit.spot.y))
        let camera = MKMapCamera(lookingAtCenter: center.coordinate, fromDistance: meters / lens.scale, pitch: 0, heading: 0)
        // Flying across a city shows only grey tiles on the way.
        let isNear = MKMapPoint(map.camera.centerCoordinate).distance(to: center) < meters * map.bounds.height * 12
        guard animated, target.glides, isNear, !UIAccessibility.isReduceMotionEnabled else { map.setCamera(camera, animated: false); return }
        UIView.animate(withDuration: 0.5, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) { map.camera = camera }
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
    }

    @objc private func moved() { hand.hasMoved = true }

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
        guard map.window != nil, shown != nil else { return }
        if let look { dress(map, in: look) }
        scene.rest(map)
    }

    func show(_ marks: [MapMark], on map: MKMapView, animated: Bool) {
        let ids = Set(marks.map(\.id))
        for (id, pin) in pins where !ids.contains(id) {
            map.removeAnnotation(pin)
            pins[id] = nil
        }
        for mark in marks {
            if let pin = pins[mark.id] {
                guard pin.mark != mark else { continue }
                let old = pin.mark
                pin.mark = mark
                if old.point != mark.point {
                    if animated { UIView.animate(withDuration: 0.6, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) { pin.coordinate = mark.point.coordinate } }
                    else { pin.coordinate = mark.point.coordinate }
                }
                if let view = map.view(for: pin) as? PersonPinView { view.show(mark, animated: animated) }
            } else {
                let pin = PersonPin(mark)
                pins[mark.id] = pin
                map.addAnnotation(pin)
            }
        }
        circle(marks, on: map)
    }

    /// How far off a place that is no longer live may be.
    private func circle(_ marks: [MapMark], on map: MKMapView) {
        var wanted: [Person.ID: MKCircle] = [:]
        for mark in marks where !mark.isLive {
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
        guard let pin = annotation as? PersonPin else { return nil }
        let view = PersonPinView(annotation: pin, reuseIdentifier: nil)
        view.tapped = { [weak self, weak pin] in if let pin { self?.select(pin.mark.person) } }
        view.show(pin.mark, animated: false)
        return view
    }

    func mapView(_ map: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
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
        if look != old {
            drawn = look
            host.rootView = PinPicture(look: look)
        }
        if animated, let old, old.size != look.size, !UIAccessibility.isReduceMotionEnabled {
            let scale = old.size.rawValue / look.size.rawValue
            host.view.transform = CGAffineTransform(scaleX: scale, y: scale)
            UIView.animate(springDuration: 0.38, bounce: 0.12, options: .allowUserInteraction) { self.host.view.transform = .identity }
        }
        zPriority = mark.size == .chosen ? .max : .defaultUnselected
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
