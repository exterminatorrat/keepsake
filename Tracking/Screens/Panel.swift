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
            var all: [Stop] = [.low]
            if middle < low { all.append(.middle) }
            if full < middle { all.append(.full) }
            return all
        }
    }

    /// What a finger that moves sideways does, like going to the next person. Not at full height.
    struct Sideways {
        let changed: (CGFloat) -> Void
        /// How far it moved, and how fast.
        let ended: (CGFloat, CGFloat) -> Void
    }

    /// The height it rests at, or is on its way to.
    fileprivate(set) var stop: Stop
    /// The height it is closest to while a finger holds it.
    fileprivate(set) var nearest: Stop
    @ObservationIgnored fileprivate weak var controller: PanelController?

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

/// Puts a sheet over whatever lies behind it, with the controls that float just above its edge.
/// `content` is laid out once, as tall as the sheet is at full height, and only moved after that.
struct PanelHost<Content: View, Floating: View>: UIViewControllerRepresentable {
    let panel: Panel
    let heights: Panel.Heights
    /// How dark the map behind gets at full height.
    var dim: Double = 0
    var sideways: Panel.Sideways?
    /// Pulling it far below its lowest height, where that means something.
    var putAway: (() -> Void)?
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
        controller.dim = dim
        controller.sideways = sideways
        controller.putAway = putAway
        controller.use(heights)
    }
}

/// Moves the sheet: with the finger while it is held, and on the system's own animation server once it is let go,
/// so nothing the app does meanwhile can make it stutter.
final class PanelController: UIViewController, UIGestureRecognizerDelegate {
    var dim: Double = 0
    var sideways: Panel.Sideways?
    var putAway: (() -> Void)?

    private let panel: Panel
    private let content: UIViewController
    private let floating: UIViewController
    private var heights: Panel.Heights

    private let shade = UIView()
    private let sheet = UIView()
    private let clip = UIView()
    private let grabber = PanelGrabber()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private static let radius: CGFloat = 34

    /// Where the sheet's edge is, or will be once it stops.
    private var top: CGFloat = 0
    private var mover: UIViewPropertyAnimator?
    private var size = CGSize.zero
    private var held: (from: CGFloat, stop: Panel.Stop)?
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
        shade.backgroundColor = UIColor(Color(hex: 0x212530))
        shade.isUserInteractionEnabled = false
        view.addSubview(shade)

        addChild(floating)
        view.addSubview(floating.view)
        floating.didMove(toParent: self)

        sheet.backgroundColor = .clear
        sheet.accessibilityIdentifier = "panel"
        sheet.layer.shadowColor = UIColor(Color(hex: 0x1F2232)).cgColor
        sheet.layer.shadowOpacity = 0.13
        sheet.layer.shadowRadius = 10
        sheet.layer.shadowOffset = CGSize(width: 0, height: -4)
        view.addSubview(sheet)

        clip.backgroundColor = UIColor(Color(hex: 0xF7F7F9))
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

        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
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
        shade.frame = view.bounds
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
        let travel = heights.middle - heights.full
        let open = travel > 0 ? min(1, max(0, (heights.middle - top) / travel)) : 0
        let moved = CGAffineTransform(translationX: 0, y: top)
        sheet.transform = moved
        floating.view.transform = moved
        floating.view.alpha = 1 - open
        shade.alpha = dim * open
    }

    /// Leaves the sheet exactly where it is seen.
    private func catchIt() -> CGFloat {
        let now = live
        mover?.stopAnimation(true)
        mover = nil
        place(now)
        return now
    }

    func settle(velocity: CGFloat = 0, animated: Bool = true) {
        guard size != .zero else { return }
        held = nil
        let goal = heights[panel.stop]
        grabber.stop = panel.stop
        if goal > heights.full { rewind() }
        let from = catchIt()
        guard animated, view.window != nil, abs(goal - from) > 0.5 || abs(velocity) > 50 else { place(goal); return }
        let timing: any UITimingCurveProvider
        if UIAccessibility.isReduceMotionEnabled {
            timing = UICubicTimingParameters(animationCurve: .easeOut)
        } else {
            // Carries the finger's speed on. Only a real flick swings past its stop, and only a little.
            let distance = goal - from
            let speed = abs(distance) > 1 ? min(25, max(-25, velocity / distance)) : 0
            let response = 0.36, damping = abs(velocity) > 900 ? 0.86 : 1.0
            timing = UISpringTimingParameters(mass: 1, stiffness: pow(2 * .pi / response, 2), damping: 4 * .pi * damping / response,
                                              initialVelocity: CGVector(dx: speed, dy: speed))
        }
        let mover = UIViewPropertyAnimator(duration: 0.18, timingParameters: timing)
        mover.addAnimations { self.place(goal) }
        mover.addCompletion { [weak self, weak mover] _ in if let self, self.mover === mover { self.mover = nil } }
        self.mover = mover
        mover.startAnimation()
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

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        let move = pan.translation(in: view), speed = pan.velocity(in: view)
        if isSideways {
            switch pan.state {
            case .began, .changed: sideways?.changed(move.x)
            case .ended: sideways?.ended(move.x, speed.x)
            default: sideways?.ended(0, 0)
            }
            return
        }
        switch pan.state {
        case .began:
            held = (catchIt(), panel.stop)
            // The distance the finger needed to be noticed is not part of the move.
            pan.setTranslation(.zero, in: view)
            haptic.prepare()
        case .changed:
            guard let held else { return }
            let top = eased(held.from + move.y)
            place(top)
            let near = closest(to: top)
            if panel.nearest != near { panel.nearest = near }
        case .ended: release(move.y, speed.y)
        case .cancelled, .failed: settle()
        default: break
        }
    }

    private func release(_ move: CGFloat, _ speed: CGFloat) {
        guard let held else { return }
        let here = held.from + move
        // Where the same flick would bring a list to rest.
        let end = here + speed * 0.099
        if let putAway, held.stop == .low, end > heights.low + 120 {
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
        heights.choices.min { abs(heights[$0] - top) < abs(heights[$1] - top) } ?? .low
    }

    /// One to one between the ends, and ever heavier past them.
    private func eased(_ top: CGFloat) -> CGFloat {
        func heavy(_ over: CGFloat) -> CGFloat { (1 - 1 / (over * 0.55 / 160 + 1)) * 160 }
        if top < heights.full { return heights.full - heavy(heights.full - top) }
        if top > heights.low { return heights.low + heavy(top - heights.low) }
        return top
    }

    /// Gives way to the list inside at full height, and takes over when that is at its start and the finger pulls down.
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let speed = pan.velocity(in: view)
        let point = pan.location(in: content.view)
        isSideways = abs(speed.x) > abs(speed.y)
        if isSideways {
            guard panel.stop != .full else { return false }
            if sideways == nil { isSideways = false }
            return true
        }
        guard panel.stop == .full, let list = lists(at: point, in: content.view).first else { return true }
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
            guard let list = child as? UIScrollView, list.contentSize.height > list.bounds.height else { return deeper }
            return deeper + [list]
        }
    }
}

/// What the sheet holds scrolls only at full height. Lower, every finger moves the sheet.
/// On its own, so that only this is drawn again when the sheet stops somewhere else.
struct ScrollsWhenOpen: ViewModifier {
    let panel: Panel

    func body(content: Content) -> some View { content.scrollDisabled(panel.stop != .full) }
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

    override init(frame: CGRect) {
        super.init(frame: frame)
        bar.backgroundColor = UIColor(Color.grabber)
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
        bar.frame = CGRect(x: bounds.midX - 18, y: 10, width: 36, height: 5)
    }

    override func accessibilityActivate() -> Bool {
        sendActions(for: .primaryActionTriggered)
        return true
    }

    override func accessibilityIncrement() { step(1) }
    override func accessibilityDecrement() { step(-1) }
}
