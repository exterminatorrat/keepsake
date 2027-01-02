import Observation
import SwiftUI
import UIKit

/// The one sheet over the map. It has three heights, whatever it holds, and this is how the rest of the app sees it.
///
/// `stop` and `nearest` change once in a move, never once a frame, so anything may read them. Where the sheet is between
/// two heights is known only to `PanelController`, which moves it without asking SwiftUI to draw anything again.
@Observable @MainActor
final class Panel {
    enum Stop: Int, CaseIterable { case low, middle, full }

    /// Where the sheet's upper edge is at each height, counted from the top of the screen.
    /// Two equal numbers leave out a height.
    struct Heights: Equatable {
        var low: CGFloat
        var middle: CGFloat
        var full: CGFloat

        subscript(stop: Stop) -> CGFloat {
            switch stop {
            case .low: low
            case .middle: middle
            case .full: full
            }
        }

        /// The heights a finger can choose between, lowest first.
        fileprivate var choices: [Stop] {
            var all: [Stop] = middle < low ? [.low, .middle] : [.middle]
            if full < middle { all.append(.full) }
            return all
        }
    }

    /// What a finger that moves sideways does, like going to the next person.
    struct Sideways {
        /// Only a finger that lands here, counted from the sheet's edge. Nil is anywhere on it.
        var band: ClosedRange<CGFloat>?
        /// How far it has moved, and where it is across the sheet.
        let changed: (CGFloat, CGFloat) -> Void
        /// How far it moved, and how fast.
        let ended: (CGFloat, CGFloat) -> Void
    }

    /// The height it rests at, or is on its way to.
    fileprivate(set) var stop: Stop
    /// The height it is closest to while a finger holds it.
    fileprivate(set) var nearest: Stop
    /// For the few things inside the sheet that go along with it, like a face on its way into a row.
    let edge = PanelEdge()
    /// How long the sheet takes to settle, in seconds.
    @ObservationIgnored var pace = Panel.usualPace
    static let usualPace = 0.38
    /// Whether the usual height already shows everything a sheet can, so that there is nothing to pull up and the list scrolls.
    fileprivate(set) var isWhole = false
    @ObservationIgnored fileprivate weak var controller: PanelController?
    /// While a finger moves the sheet or its list, nobody in it may change places.
    var isHeld: Bool { controller?.isHeld ?? false }

    init(_ stop: Stop) {
        self.stop = stop
        nearest = stop
    }

    func move(to stop: Stop, animated: Bool = true) {
        if self.stop != stop { self.stop = stop }
        if nearest != stop { nearest = stop }
        controller?.settle(animated: animated)
    }

    /// One height up, and from the top back down.
    fileprivate func cycle(_ choices: [Stop]) {
        guard let index = choices.firstIndex(of: stop) else { return move(to: choices.last ?? .low) }
        move(to: choices[(index + 1) % choices.count])
    }
}

/// Where the sheet's upper edge is, which changes with every frame of a move.
/// Only what moves, grows or fades with the sheet may read this, never anything that has to be laid out.
@Observable @MainActor
final class PanelEdge {
    /// Nil until the sheet is on screen.
    fileprivate(set) var top: CGFloat?
}

/// Puts a sheet over whatever lies behind it, with the controls that float just above its edge.
/// `content` is laid out once, as tall as the sheet is at full height, and only moved after that.
struct PanelHost<Content: View, Floating: View>: UIViewControllerRepresentable {
    let panel: Panel
    let heights: Panel.Heights
    var sideways: Panel.Sideways?
    /// Pulling it far below its lowest height, where that means something.
    var putAway: (() -> Void)?
    /// The small bar at the top of the sheet.
    var grabber = Color.grabber
    @ViewBuilder let content: Content
    /// Hangs from the right edge, its lower edge on the sheet's upper edge.
    @ViewBuilder let floating: Floating

    /// The environment doesn't reach into another hosting controller by itself.
    struct Root<Inner: View>: View {
        let inner: Inner
        let values: EnvironmentValues

        var body: some View { inner.environment(\.self, values) }
    }

    @MainActor final class Coordinator {
        var content: UIHostingController<Root<Content>>?
        var floating: UIHostingController<Root<Floating>>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> PanelController {
        let inside = UIHostingController(rootView: Root(inner: content, values: context.environment))
        let above = UIHostingController(rootView: Root(inner: floating, values: context.environment))
        for host in [inside, above] as [UIViewController] { host.view.backgroundColor = .clear }
        inside.safeAreaRegions = []
        above.safeAreaRegions = []
        context.coordinator.content = inside
        context.coordinator.floating = above
        let controller = PanelController(panel: panel, heights: heights, content: inside, floating: above)
        update(controller)
        return controller
    }

    func updateUIViewController(_ controller: PanelController, context: Context) {
        context.coordinator.content?.rootView = Root(inner: content, values: context.environment)
        context.coordinator.floating?.rootView = Root(inner: floating, values: context.environment)
        update(controller)
    }

    private func update(_ controller: PanelController) {
        controller.sideways = sideways
        controller.putAway = putAway
        controller.color = UIColor(grabber)
        controller.use(heights)
    }
}

/// Moves the sheet: with the finger while it is held, and on the system's own animation server once it is let go,
/// so nothing the app does meanwhile can make it stutter.
final class PanelController: UIViewController, UIGestureRecognizerDelegate {
    var sideways: Panel.Sideways?
    var putAway: (() -> Void)?

    private let panel: Panel
    private let content: UIViewController
    private let floating: UIViewController
    private var heights: Panel.Heights

    private let sheet = UIView()
    private let clip = UIView()
    private let grabber = PanelGrabber()
    var color = UIColor(Color.grabber) {
        didSet { if color != oldValue { grabber.color = color } }
    }
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private static let radius: CGFloat = 28

    /// Where the sheet's edge is, or will be once it stops.
    private var top: CGFloat = 0
    private var mover: UIViewPropertyAnimator? {
        didSet { if mover == nil { link?.invalidate(); link = nil } }
    }
    /// Tells what rides along with the sheet where it is, for as long as the system moves it.
    private var link: CADisplayLink?
    private var size = CGSize.zero
    private var held: (from: CGFloat, stop: Panel.Stop)?
    private var unnoticed: CGFloat = 0
    private var isSideways = false

    init(panel: Panel, heights: Panel.Heights, content: UIViewController, floating: UIViewController) {
        self.panel = panel
        self.heights = heights
        self.content = content
        self.floating = floating
        super.init(nibName: nil, bundle: nil)
        panel.controller = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let view = PanelBackdrop()
        // A sheet that is still moving can be caught where the eye sees it, not where it will end.
        view.catches = { [weak self] point in
            guard let self, mover != nil, abs(live - top) > 6, point.y > live - 14 else { return nil }
            return sheet
        }
        self.view = view
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(floating)
        view.addSubview(floating.view)
        floating.didMove(toParent: self)

        sheet.backgroundColor = .clear
        sheet.accessibilityIdentifier = "panel"
        sheet.layer.shadowColor = UIColor(Color(hex: 0x17172F)).cgColor
        sheet.layer.shadowOpacity = 0.12
        sheet.layer.shadowRadius = 8
        sheet.layer.shadowOffset = CGSize(width: 0, height: -2)
        view.addSubview(sheet)

        clip.backgroundColor = .white
        clip.layer.cornerRadius = Self.radius
        clip.layer.cornerCurve = .continuous
        clip.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        clip.clipsToBounds = true
        sheet.addSubview(clip)

        addChild(content)
        clip.addSubview(content.view)
        content.didMove(toParent: self)

        grabber.addAction(UIAction { [weak self] _ in self?.cycle() }, for: .primaryActionTriggered)
        grabber.step = { [weak self] step in self?.step(step) }
        sheet.addSubview(grabber)

        let pan = PanelFinger(target: self, action: #selector(drag))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.missed = { [weak self, unowned pan] in self?.finish(pan) }
        sheet.addGestureRecognizer(pan)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard view.bounds.size != size, view.bounds.width > 0 else { return }
        size = view.bounds.size
        arrange()
        settle(animated: false)
    }

    /// The sheet is always as tall as the screen, so its foot never shows while it overshoots.
    private func arrange() {
        sheet.bounds = CGRect(origin: .zero, size: size)
        sheet.center = CGPoint(x: size.width / 2, y: size.height / 2)
        clip.frame = sheet.bounds
        content.view.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height - heights.full)
        sheet.layer.shadowPath = UIBezierPath(roundedRect: sheet.bounds, cornerRadius: Self.radius).cgPath
        grabber.frame = CGRect(x: size.width / 2 - 60, y: 0, width: 120, height: 28)
        fitFloating()
    }

    private func fitFloating() {
        let fitting = floating.view.sizeThatFits(size)
        let frame = CGRect(x: size.width - fitting.width, y: -fitting.height, width: fitting.width, height: fitting.height)
        guard floating.view.bounds.size != frame.size || floating.view.center.x != frame.midX else { return }
        floating.view.bounds = CGRect(origin: .zero, size: frame.size)
        floating.view.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Other content can have other heights. The same sheet goes to them from wherever it is.
    func use(_ new: Panel.Heights) {
        let isWhole = new.middle <= new.full && new.low <= new.full
        if panel.isWhole != isWhole { panel.isWhole = isWhole }
        guard size != .zero else { heights = new; return }
        defer { fitFloating() }
        guard new != heights else { return }
        heights = new
        arrange()
        if held == nil { settle() }
    }

    // MARK: Moving

    /// Where the sheet's edge is on screen right now.
    private var live: CGFloat {
        guard mover != nil, let layer = sheet.layer.presentation() else { return top }
        return layer.affineTransform().ty
    }

    private func place(_ top: CGFloat) {
        self.top = top
        // The buttons over the map are gone before they would reach what stands at the top of the screen.
        let travel = heights.middle - heights.full
        let room = travel > 0 ? min(1, max(0, ((top - heights.full) / travel - 0.45) / 0.32)) : 1
        let moved = CGAffineTransform(translationX: 0, y: top)
        sheet.transform = moved
        floating.view.transform = moved
        floating.view.alpha = room
    }

    /// Leaves the sheet exactly where it is seen.
    private func catchIt() -> CGFloat {
        let now = live
        mover?.stopAnimation(true)
        mover = nil
        place(now)
        follow(now)
        return now
    }

    func settle(velocity: CGFloat = 0, animated: Bool = true) {
        guard size != .zero else { return }
        held = nil
        let goal = heights[panel.stop]
        grabber.stop = panel.stop
        if goal > heights.full { rewind() }
        let from = catchIt()
        guard animated, view.window != nil, abs(goal - from) > 0.5 || abs(velocity) > 50 else { place(goal); follow(goal); return }
        let timing: any UITimingCurveProvider
        if UIAccessibility.isReduceMotionEnabled {
            timing = UICubicTimingParameters(animationCurve: .easeOut)
        } else {
            // Carries the finger's speed on. Only a real flick swings past its stop, and only a little.
            let distance = goal - from
            let speed = abs(distance) > 1 ? min(25, max(-25, velocity / distance)) : 0
            let response = panel.pace, damping = abs(velocity) > 900 ? 0.86 : 1.0
            let stiffness = pow(2 * .pi / response, 2), friction = 4 * .pi * damping / response
            timing = UISpringTimingParameters(mass: 1, stiffness: stiffness, damping: friction, initialVelocity: CGVector(dx: speed, dy: speed))
        }
        let mover = UIViewPropertyAnimator(duration: 0.18, timingParameters: timing)
        mover.addAnimations { self.place(goal) }
        mover.addCompletion { [weak self, weak mover] _ in
            guard let self, self.mover === mover else { return }
            self.mover = nil
            follow(goal)
        }
        self.mover = mover
        mover.startAnimation()
        // Not an animation of their own beside this one: after a busy moment the two would be in different places, and some never arrived.
        let link = CADisplayLink(target: self, selector: #selector(ride))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func ride() { follow(live) }

    private func follow(_ top: CGFloat) { if panel.edge.top != top { panel.edge.top = top } }

    var isHeld: Bool {
        held != nil || mover != nil || lists(at: CGPoint(x: size.width / 2, y: content.view.bounds.midY), in: content.view)
            .contains { $0.isTracking || $0.isDecelerating }
    }

    /// Lower than full height, every list shows its start.
    private func rewind() {
        for list in lists(at: CGPoint(x: size.width / 2, y: content.view.bounds.midY), in: content.view) {
            let start = -list.adjustedContentInset.top
            if list.contentOffset.y > start + 1 { list.setContentOffset(CGPoint(x: 0, y: start), animated: view.window != nil) }
        }
    }

    private func cycle() {
        haptic.impactOccurred()
        panel.cycle(heights.choices)
    }

    private func step(_ step: Int) {
        let choices = heights.choices
        let index = (choices.firstIndex(of: panel.stop) ?? 0) + step
        guard choices.indices.contains(index) else { return }
        panel.move(to: choices[index])
    }

    // MARK: The finger

    @objc private func drag(_ pan: PanelFinger) {
        pan.isHeard = true
        // Word of it can still come after it was answered.
        guard !pan.isAnswered else { return }
        let move = pan.move, speed = pan.speed
        if isSideways {
            switch pan.state {
            case .began, .changed: sideways?.changed(move.x, pan.location(in: view).x)
            case .ended: sideways?.ended(move.x, speed.x)
            default: sideways?.ended(0, 0)
            }
            return
        }
        // A very quick finger can be gone before the first word of it arrives.
        if pan.state == .began || pan.state == .ended && held == nil {
            held = (catchIt(), panel.stop)
            // The little the finger needed to be noticed is not part of the move. All beyond it is:
            // a quick flick can be over before this is called a second time.
            unnoticed = min(10, max(-10, move.y))
            haptic.prepare()
        }
        let way = move.y - unnoticed
        switch pan.state {
        case .began, .changed: carry(way)
        case .ended: release(way, speed.y)
        case .cancelled, .failed: settle()
        default: break
        }
    }

    /// A finger that came and went without a word still gets where it was going.
    private func finish(_ pan: PanelFinger) {
        guard wants(pan) else { return }
        pan.isAnswered = true
        let move = pan.move, speed = pan.speed
        if isSideways { sideways?.ended(move.x, speed.x); return }
        held = (catchIt(), panel.stop)
        release(move.y, speed.y)
    }

    private func carry(_ move: CGFloat) {
        guard let held else { return }
        let top = eased(held.from + move)
        place(top)
        follow(top)
        let near = closest(to: top)
        if panel.nearest != near { panel.nearest = near }
    }

    private func release(_ move: CGFloat, _ speed: CGFloat) {
        guard let held else { return }
        let here = held.from + move
        // Where the same flick would bring a list to rest.
        let end = here + speed * 0.099
        // From full height a flick comes back to where it opened, and only a finger that goes all the way puts it away.
        if let putAway, (held.stop == .full ? here : end) > heights.low + 88 {
            self.held = nil
            haptic.impactOccurred()
            putAway()
            return
        }
        var goal = closest(to: end)
        // A flick always gets somewhere, however short it was.
        if abs(speed) > 450 {
            let onward = heights.choices.filter { speed < 0 ? heights[$0] < here - 1 : heights[$0] > here + 1 }
            if let next = speed < 0 ? onward.first : onward.last, speed < 0 ? heights[goal] > heights[next] : heights[goal] < heights[next] { goal = next }
        }
        if goal != held.stop { haptic.impactOccurred() }
        if panel.stop != goal { panel.stop = goal }
        if panel.nearest != goal { panel.nearest = goal }
        settle(velocity: speed)
    }

    private func closest(to top: CGFloat) -> Panel.Stop {
        heights.choices.min { abs(heights[$0] - top) < abs(heights[$1] - top) } ?? .middle
    }

    /// One to one between the ends, and a third as far past them.
    private func eased(_ top: CGFloat) -> CGFloat {
        let end = min(heights.low, max(heights.full, top))
        return end + (top - end) / 3
    }

    /// Gives way to the list inside at full height, and takes over when that is at its start and the finger pulls down.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? PanelFinger else { return true }
        pan.isRefused = !wants(pan)
        return !pan.isRefused
    }

    private func wants(_ pan: PanelFinger) -> Bool {
        let move = pan.move
        // A finger that is first heard of when it is already far away has no speed yet.
        let speed = pan.speed == .zero ? move : pan.speed
        // Where it was put down, which can be above a list that it has reached by now.
        let now = pan.location(in: content.view), point = CGPoint(x: now.x - move.x, y: now.y - move.y)
        isSideways = abs(speed.x) > abs(speed.y)
        if isSideways {
            if let sideways, sideways.band?.contains(point.y) ?? true { return true }
            guard panel.stop != .full else { return false }
            isSideways = false
            // A row of faces that goes on past the edge takes this finger itself.
            return !lists(at: point, in: content.view).contains { $0.contentSize.width > $0.bounds.width + 1 }
        }
        guard panel.stop == .full || panel.isWhole, let list = lists(at: point, in: content.view).first(where: { $0.contentSize.height > $0.bounds.height }) else { return true }
        return speed.y > 0 && list.contentOffset.y <= 1 - list.adjustedContentInset.top
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer && other.view is UIScrollView
    }

    /// The lists under a point that have more to show than fits, the one in front first.
    private func lists(at point: CGPoint, in view: UIView) -> [UIScrollView] {
        view.subviews.reversed().flatMap { child -> [UIScrollView] in
            let inside = child.convert(point, from: view)
            guard !child.isHidden, child.bounds.contains(inside) else { return [] }
            let deeper = lists(at: inside, in: child)
            guard let list = child as? UIScrollView, list.contentSize.height > list.bounds.height || list.contentSize.width > list.bounds.width + 1 else { return deeper }
            return deeper + [list]
        }
    }
}

/// What the sheet holds scrolls only at full height. Lower, every finger moves the sheet.
/// On its own, so that only this is drawn again when the sheet stops somewhere else.
struct ScrollsWhenOpen: ViewModifier {
    let panel: Panel

    func body(content: Content) -> some View { content.scrollDisabled(panel.stop != .full && !panel.isWhole) }
}

/// Once a finger moves the sheet, no button under it can take that finger back.
/// It measures the finger itself. After a busy moment the system's own numbers can be those of a while ago,
/// and say up when the finger has long turned down.
private final class PanelFinger: UIPanGestureRecognizer {
    /// Called when a whole move was over before any of it was told.
    var missed: () -> Void = {}
    var isHeard = false
    var isRefused = false
    var isAnswered = false

    private weak var finger: UITouch?
    private var turn = 0
    private var start = CGPoint.zero
    private var spots: [(time: TimeInterval, point: CGPoint)] = []

    /// From where the finger came down to where it is.
    var move: CGPoint { spots.last.map { CGPoint(x: $0.point.x - start.x, y: $0.point.y - start.y) } ?? .zero }

    /// Points a second over the last moment. A finger that rested before it was lifted has none.
    var speed: CGPoint {
        guard let last = spots.last, let first = spots.last(where: { last.time - $0.time >= 0.06 }) ?? spots.first, last.time > first.time else { return .zero }
        let time = max(0.016, last.time - first.time)
        return CGPoint(x: (last.point.x - first.point.x) / time, y: (last.point.y - first.point.y) / time)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if finger.map({ $0.phase == .ended || $0.phase == .cancelled }) ?? true, let touch = touches.first {
            finger = touch
            turn += 1
            start = touch.location(in: nil)
            spots = [(touch.timestamp, start)]
            isHeard = false
            isRefused = false
            isAnswered = false
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        note(touches)
        super.touchesMoved(touches, with: event)
    }

    /// With so few words from a finger that it has begun and ended by the second, the system can leave out both.
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        note(touches)
        super.touchesEnded(touches, with: event)
        guard !isHeard, !isRefused, max(abs(move.x), abs(move.y)) > 10 else { return }
        DispatchQueue.main.async { [self, turn] in
            if !isHeard, !isRefused, self.turn == turn { missed() }
        }
    }

    override func reset() {
        super.reset()
        finger = nil
    }

    private func note(_ touches: Set<UITouch>) {
        guard let finger, touches.contains(finger) else { return }
        spots.append((finger.timestamp, finger.location(in: nil)))
        if spots.count > 24 { spots.removeFirst(8) }
    }

    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer && super.canBePrevented(by: other) }
}

/// Everything beside the sheet belongs to the map behind it.
private final class PanelBackdrop: UIView {
    var catches: (CGPoint) -> UIView? = { _ in nil }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let caught = catches(point) { return caught }
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// The small bar at the sheet's edge. A tap goes on to the next height, and VoiceOver moves it up and down.
private final class PanelGrabber: UIControl {
    var step: (Int) -> Void = { _ in }
    var stop = Panel.Stop.middle
    private let bar = UIView()
    var color = UIColor(Color.grabber) {
        didSet { UIView.animate(withDuration: 0.2) { self.bar.backgroundColor = self.color } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        bar.backgroundColor = color
        bar.layer.cornerRadius = 2.5
        bar.isUserInteractionEnabled = false
        addSubview(bar)
        isAccessibilityElement = true
        accessibilityIdentifier = "panel-grabber"
        accessibilityTraits = .adjustable
        accessibilityLabel = "Panel"
        accessibilityHint = "Double tap for the next height"
        addAction(UIAction { [weak self] _ in self?.sendActions(for: .primaryActionTriggered) }, for: .touchUpInside)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.bar.alpha = self.isHighlighted ? 0.6 : 1
            }
        }
    }

    override var accessibilityValue: String? {
        get {
            switch stop {
            case .low: "Low"
            case .middle: "Half open"
            case .full: "Open"
            }
        }
        set {}
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bar.frame = CGRect(x: bounds.midX - 18, y: 7, width: 36, height: 5)
    }

    override func accessibilityActivate() -> Bool {
        sendActions(for: .primaryActionTriggered)
        return true
    }

    override func accessibilityIncrement() { step(1) }
    override func accessibilityDecrement() { step(-1) }
}
