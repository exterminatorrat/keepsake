import MapKit
import UIKit

/// Check branch only. Writes down, on every frame, where the map and the panel really are.
@MainActor
final class MotionProbe: NSObject {
    private static var shared: MotionProbe?
    private static let writer = DispatchQueue(label: "probe", qos: .userInitiated)
    private var link: CADisplayLink?
    private var rows = ""
    private weak var map: MKMapView?
    private weak var sheet: UIView?
    private var anchor = CLLocationCoordinate2D(latitude: SampleStreets.home.latitude, longitude: SampleStreets.home.longitude)
    private var busy: CFTimeInterval = 0
    private var awake: CFTimeInterval = 0
    private var ticks = 0
    private var file = URL.documentsDirectory.appending(path: "probe.csv")

    /// Every touch the app is given, and what the panel's finger follower makes of it.
    private let touches = TouchLog(target: nil, action: nil)
    fileprivate static var touch = ""
    static func say(_ word: String) { touch += " " + word }

    static func start() {
        guard UserDefaults.standard.bool(forKey: "probe"), shared == nil else { return }
        let probe = MotionProbe()
        shared = probe
        try? "t,busy,mapx,mapy,altitude,lat,lon,margin,sheet,far,touch,pan\n".write(to: probe.file, atomically: true, encoding: .utf8)
        probe.awake = CACurrentMediaTime()
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, activity in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                if activity == .afterWaiting { probe.awake = now } else { probe.busy += now - probe.awake; probe.awake = now }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        let link = CADisplayLink(target: probe, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        probe.link = link
    }

    private func find<V: UIView>(_ type: V.Type, in view: UIView, where test: (V) -> Bool) -> V? {
        if let match = view as? V, test(match) { return match }
        for child in view.subviews.reversed() where !child.isHidden { if let match = find(type, in: child, where: test) { return match } }
        return nil
    }

    /// Where a point of a view is drawn right now, with every running animation counted in.
    private func onScreen(_ point: CGPoint, in view: UIView) -> CGPoint {
        var point = point
        var layer: CALayer? = view.layer
        while let current = layer, let above = current.superlayer {
            let drawn = current.presentation() ?? current
            let bounds = drawn.bounds
            let moved = CGPoint(x: point.x - bounds.minX - bounds.width * drawn.anchorPoint.x, y: point.y - bounds.minY - bounds.height * drawn.anchorPoint.y)
                .applying(drawn.affineTransform())
            point = CGPoint(x: moved.x + drawn.position.x, y: moved.y + drawn.position.y)
            layer = above
        }
        return point
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        if map?.window == nil { map = find(MKMapView.self, in: window) { $0.bounds.height > 400 } }
        var row = String(format: "%.4f,%.2f", link.timestamp, busy * 1000)
        busy = 0
        if let map, map.window != nil {
            let spot = onScreen(map.convert(anchor, toPointTo: map), in: map)
            let far = onScreen(map.convert(CLLocationCoordinate2D(latitude: anchor.latitude + 0.001, longitude: anchor.longitude), toPointTo: map), in: map)
            row += String(format: ",%.2f,%.2f,%.1f,%.7f,%.7f,%.1f", spot.x, spot.y, map.camera.centerCoordinateDistance, map.centerCoordinate.latitude, map.centerCoordinate.longitude, map.layoutMargins.bottom)
            if sheet?.window == nil {
                sheet = find(UIView.self, in: window) { $0.accessibilityIdentifier == "panel" }
                    ?? find(UIScrollView.self, in: window) { scroll in
                        scroll.bounds.width > 300 && !(scroll.superview is MKMapView) && !scroll.isDescendant(of: map)
                    }
            }
            if let sheet { row += String(format: ",%.2f", onScreen(sheet.bounds.origin, in: sheet).y) } else { row += "," }
            row += String(format: ",%.2f", spot.y - far.y)
        } else { row += ",,,,,,,," }
        if touches.view !== window { window.addGestureRecognizer(touches) }
        let pan = sheet?.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer }.first
        row += ",\(Self.touch),\(pan.map { String($0.state.rawValue) + ($0.state == .ended ? "@\(Int($0.velocity(in: nil).y))" : "") } ?? "")"
        Self.touch = ""
        rows += row + "\n"
        ticks += 1
        // Often, so that an app that ends leaves its last moments behind.
        if ticks % 6 == 0 {
            let text = rows
            rows = ""
            let file = file
            Self.writer.async {
                guard let handle = try? FileHandle(forWritingTo: file) else { return }
                handle.seekToEndOfFile()
                handle.write(Data(text.utf8))
                try? handle.close()
            }
        }
    }
}

/// Sees touches and takes none.
private final class TouchLog: UIGestureRecognizer {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }
    private func note(_ kind: String, _ touches: Set<UITouch>) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: nil)
        let busy = (touch.gestureRecognizers ?? []).filter { $0.state == .began || $0.state == .changed }.map { String(describing: type(of: $0)) }
        MotionProbe.touch += " \(kind)\(Int(point.x))/\(Int(point.y)) " + busy.joined(separator: " ")
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { note("down", touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { note("move", touches) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { note("up", touches); state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { note("lost", touches); state = .failed }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
