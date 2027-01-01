import MapKit
import SwiftUI
import UIKit

/// Someone on the map.
struct MapMark: Identifiable, Equatable {
    let person: Person
    let point: DayJournal.Point
    let isLive: Bool
    /// The one the map is about. Drawn over the others.
    let isChosen: Bool
    /// While one person's sheet is open, everyone's picture is a little smaller.
    let isClose: Bool

    var id: Person.ID { person.id }
    fileprivate var style: Pin.Style { isClose ? (isChosen ? .memberSelected : .member) : isChosen ? .homeSelected : .home }
}

/// A place to show, and where on screen it goes. Only a new `number` moves the map.
struct MapTarget {
    let place: MKMapPoint
    let fit: MapFit
    var number = 0
    var glides = true

    /// Meters shown by one point of the design's maps.
    static let scale: CGFloat = 1.92

    /// Where the person in view stands: the middle of what the buttons and the sheet at its usual height leave free.
    static func spot(_ stage: Stage, isMember: Bool) -> CGPoint {
        CGPoint(x: stage.size.width / 2, y: isMember ? (104 + stage.person.low) / 2 : (stage.home.middle - 4) / 2)
    }

    /// Everyone near the person in view, between the top buttons and the sheet at its usual height.
    static func around(_ point: DayJournal.Point, others: [DayJournal.Point], stage: Stage, isMember: Bool) -> MapTarget {
        let place = MKMapPoint(point.coordinate)
        let sheet = isMember ? stage.person.low : stage.home.middle
        let unit = MKMapPointsPerMeterAtLatitude(place.coordinate.latitude) * scale
        let person = isMember ? MapFit.Pin(radius: 32.5, below: 59.5) : MapFit.Pin(radius: 36.5, below: 66.5)
        let around = others.map { other in
            let other = MKMapPoint(other.coordinate)
            return MapFit.Pin(offset: CGSize(width: (other.x - place.x) / unit, height: (other.y - place.y) / unit), radius: isMember ? 22.5 : 24.5)
        }
        let top = stage.top + 84
        let fit = MapFit.around(person, others: around, spot: spot(stage, isMember: isMember), room: MapFit.Room(
            free: CGRect(x: 8, y: top, width: stage.size.width - 16, height: sheet - 4 - top),
            taken: [CGRect(x: stage.size.width - 68, y: sheet - 123, width: 52, height: 113)]
        ))
        return MapTarget(place: place, fit: fit)
    }
}

/// Whether someone has moved the map by hand since it was last sent somewhere.
@MainActor final class MapHand { var hasMoved = false }

/// Apple's map with people on it. Its size and margins never change, so nothing but a new target moves it.
struct PeopleMap<Face: View>: UIViewRepresentable {
    let marks: [MapMark]
    let target: MapTarget?
    let satellite: Bool
    /// What the sheet covers at its lowest, which Apple's own label stays above.
    let bottom: CGFloat
    let hand: MapHand
    let select: (Person) -> Void
    @ViewBuilder let face: (MapMark) -> Face

    func makeCoordinator() -> MapDriver { MapDriver(hand: hand) }

    func makeUIView(context: Context) -> SteadyMap {
        let map = SteadyMap()
        map.insetsLayoutMarginsFromSafeArea = false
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
        driver.face = { AnyView(face($0)) }
        driver.dress(map, satellite: satellite)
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
    var face: (MapMark) -> AnyView = { _ in AnyView(EmptyView()) }

    private let hand: MapHand
    private var pins: [Person.ID: PersonPin] = [:]
    private var circles: [Person.ID: MKCircle] = [:]
    private var satellite: Bool?
    private var shown: Int?
    private var waiting: MapTarget?
    private var lens: Lens?

    init(hand: MapHand) { self.hand = hand }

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

    func dress(_ map: MKMapView, satellite: Bool) {
        guard satellite != self.satellite else { return }
        self.satellite = satellite
        if satellite {
            map.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .flat)
        } else {
            let quiet = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            quiet.pointOfInterestFilter = .excludingAll
            map.preferredConfiguration = quiet
        }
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
                if let view = map.view(for: pin) as? PersonPinView { view.show(mark, animated: animated) { face(mark) } }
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
        view.show(pin.mark, animated: false) { face(pin.mark) }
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

/// Holds a SwiftUI picture on the map, and answers a tap at once.
private final class PersonPinView: MKAnnotationView {
    var tapped: () -> Void = {}
    private let host = UIHostingController(rootView: AnyView(EmptyView()))
    private var drawn: Look?

    /// Everything the picture shows of a mark.
    private struct Look: Equatable {
        let name: String
        let look: Int
        let isLive: Bool
        let style: Pin.Style
    }

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        // Big enough for the glow and the name, so a picture can grow without a new layout.
        frame.size = CGSize(width: 56, height: 56)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.frame = CGRect(x: 28 - 100, y: 28 - 80, width: 200, height: 160)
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
    func show(_ mark: MapMark, animated: Bool, face: () -> AnyView) {
        let look = Look(name: mark.person.name, look: mark.person.look, isLive: mark.isLive, style: mark.style), old = drawn
        if look != old {
            drawn = look
            host.rootView = face()
        }
        if animated, let old, old.style != look.style, !UIAccessibility.isReduceMotionEnabled {
            let scale = old.style.size / look.style.size
            host.view.transform = CGAffineTransform(scaleX: scale, y: scale)
            UIView.animate(springDuration: 0.35, bounce: 0.15, options: .allowUserInteraction) { self.host.view.transform = .identity }
        }
        zPriority = mark.isChosen ? .max : .defaultUnselected
        accessibilityLabel = "\(mark.person.name), \(mark.isLive ? "live" : "last known location")"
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

/// The picture of someone on the map, with their name under it when the map is about them.
struct PersonFace: View {
    let mark: MapMark
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Pin(person: mark.person, style: mark.style, isLive: mark.isLive)
            .transaction { $0.animation = nil }
            .overlay(alignment: .bottom) {
                if mark.isChosen {
                    Text(mark.person.name).inter(14, 680)
                        .padding(.horizontal, 10)
                        .frame(height: 31)
                        .background(Color.surface, in: .capsule)
                        .shade(0x1A1D2F, 0.1, y: 5, blur: 17)
                        .fixedSize()
                        .offset(y: 28)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: mark.isChosen)
    }
}
