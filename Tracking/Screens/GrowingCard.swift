import SwiftUI

/// A card that grows out of a button and goes back into it. A finger can take hold of it at any point on the way.
@Observable @MainActor
final class Growth {
    /// What the card does while a finger pulls it away.
    enum Pull {
        /// Folds up, its lower edge under the finger.
        case folds
        /// Goes down with the finger as it is.
        case drops
    }

    /// The card stands in for its button, from the first moment to the last.
    private(set) var isShown = false
    /// Everything that makes room for the card follows this.
    private(set) var isOpen = false
    /// From the button at 0 to the card at 1.
    fileprivate(set) var progress: CGFloat = 0
    /// How far it was pulled down without getting smaller.
    fileprivate(set) var drop: CGFloat = 0
    fileprivate(set) var contents: Double = 0
    /// With less motion the card fades in and out at its full size instead.
    private(set) var fade: Double = 1
    private(set) var isCalm = false

    /// Where an animation has it right now, which the values above don't tell.
    fileprivate final class Live {
        var progress: CGFloat = 0
        var drop: CGFloat = 0
    }

    @ObservationIgnored fileprivate let live = Live()
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var hold: (progress: CGFloat, drop: CGFloat)?
    private let pull: Pull
    /// What has to leave first does so in this time.
    private let delay: Double

    init(_ pull: Pull, delay: Double = 0, isShown: Bool = false) {
        self.pull = pull
        self.delay = delay
        self.isShown = isShown
    }

    /// The button is out of sight while the card stands in for it.
    var hidesButton: Bool { isShown && !isCalm }

    func open(calm: Bool) {
        guard !isOpen else { return }
        isCalm = calm
        if isShown { grow() } else { isShown = true }
    }

    /// Runs once the card has a size, and again when it is let go of halfway.
    func grow() {
        turn += 1
        withAnimation(.easeOut(duration: 0.15)) { isOpen = true }
        if isCalm {
            if progress < 1 { fade = 0 }
            (progress, drop, contents) = (1, 0, 1)
            withAnimation(.easeOut(duration: 0.2)) { fade = 1 }
            return
        }
        fade = 1
        let delay = live.progress > 0.02 ? 0 : self.delay
        withAnimation(.spring(duration: 0.38, bounce: 0).delay(delay)) { (progress, drop) = (1, 0) }
        withAnimation(.easeOut(duration: 0.2).delay(delay == 0 && live.progress > 0.02 ? 0 : delay + 0.08)) { contents = 1 }
    }

    func close() {
        guard isShown, isOpen else { return }
        turn += 1
        let turn = turn
        let done: @MainActor () -> Void = { [weak self] in
            guard let self, self.turn == turn else { return }
            (isShown, progress, drop, contents, fade) = (false, 0, 0, 0, 1)
            live.progress = 0
            live.drop = 0
        }
        withAnimation(isCalm ? .easeOut(duration: 0.2) : .spring(duration: 0.3, bounce: 0).delay(0.1)) { isOpen = false }
        if isCalm {
            withAnimation(.easeOut(duration: 0.2), completionCriteria: .logicallyComplete) { fade = 0 } completion: { done() }
            return
        }
        withAnimation(.easeOut(duration: 0.12)) { contents = 0 }
        // Until it has come to rest, or the button would jump into place.
        withAnimation(.spring(duration: 0.3, bounce: 0), completionCriteria: .removed) { (progress, drop) = (0, 0) } completion: { done() }
    }

    // MARK: The finger

    /// `length` is how much taller the card is than its button.
    fileprivate func drag(_ move: CGFloat, length: CGFloat) {
        if hold == nil {
            turn += 1
            hold = isCalm ? (1, 0) : (live.progress, live.drop)
        }
        guard let hold, !isCalm else { return }
        let next: (CGFloat, CGFloat)
        switch pull {
        case .folds: next = (min(1, max(0, hold.progress + move / max(1, length))), 0)
        case .drops:
            let drop = hold.drop + move
            // Up there is nowhere to go, and it says so by hardly following.
            next = (hold.progress, drop > 0 ? drop : drop / 8)
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { (progress, drop) = next }
    }

    fileprivate func letGo(_ move: CGFloat, speed: CGFloat, length: CGFloat) {
        let end = move + speed * 0.12
        let held = hold
        hold = nil
        let staysOpen: Bool = switch pull {
        case .folds: (held?.progress ?? 1) + end / max(1, length) > 0.55
        case .drops: (held?.drop ?? 0) + end < 70 && (held?.progress ?? 1) > 0.3
        }
        if staysOpen { grow() } else { close() }
    }
}

/// The card itself, and the catcher behind it that closes it from anywhere.
struct GrowingCard<Head: View, Content: View>: View {
    let growth: Growth
    /// The button it comes from, and the card, both in the screen's own points.
    let from: CGRect
    let to: CGRect
    let radius: CGFloat
    var fill = Color.white
    /// How dark everything behind it gets.
    var dim: Double = 0
    /// Its contents get bigger with it. Otherwise they wait in their place for the card's edge to uncover them.
    var scales = false
    /// Its list takes the finger, so only the rest of the card can be pulled.
    var hasList = false
    /// What travels from the button into the card, drawn for every step between 0 and 1.
    @ViewBuilder let head: (CGFloat) -> Head
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.ink.opacity(growth.isOpen ? dim : 0)
                .animation(.easeOut(duration: 0.2), value: growth.isOpen)
                .contentShape(.rect)
                .onTapGesture { growth.close() }
                .gesture(finger)
                .allowsHitTesting(growth.isOpen)
                .accessibilityHidden(true)
            GrowingShape(progress: growth.progress, drop: growth.drop, live: growth.live, from: from, to: to, radius: radius, fill: fill,
                         scales: scales, head: head) {
                content.opacity(growth.contents).offset(y: scales ? 0 : 8 * (1 - growth.contents))
            }
            .opacity(growth.fade)
            .highPriorityGesture(finger, including: hasList ? .subviews : .all)
            .allowsHitTesting(growth.isOpen)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { growth.close() }
        }
        .onAppear { growth.grow() }
        .sensoryFeedback(.impact(weight: .light), trigger: growth.isOpen) { _, isOpen in isOpen }
    }

    private var finger: some Gesture { growth.finger(length: to.height - from.height) }
}

extension Growth {
    func finger(length: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { self.drag($0.translation.height, length: length) }
            .onEnded { self.letGo($0.translation.height, speed: $0.velocity.height, length: length) }
    }
}

private struct GrowingShape<Head: View, Content: View>: View, Animatable {
    var progress: CGFloat
    var drop: CGFloat
    let live: Growth.Live
    let from: CGRect
    let to: CGRect
    let radius: CGFloat
    let fill: Color
    let scales: Bool
    let head: (CGFloat) -> Head
    @ViewBuilder let content: Content

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(progress, drop) }
        set { (progress, drop) = (newValue.first, newValue.second) }
    }

    var body: some View {
        let _ = (live.progress, live.drop) = (progress, drop)
        let part = max(0, progress)
        let size = CGSize(width: from.width + (to.width - from.width) * part, height: from.height + (to.height - from.height) * part)
        let x = from.minX + (to.minX - from.minX) * part, y = from.minY + (to.minY - from.minY) * part
        let shape = RoundedRectangle(cornerRadius: min(size.height / 2, from.height / 2 + (radius - from.height / 2) * part), style: .continuous)
        ZStack(alignment: .topLeading) {
            content
                .frame(width: to.width, height: to.height, alignment: .topLeading)
                .scaleEffect(scales ? size.width / max(1, to.width) : 1, anchor: .topLeading)
                .offset(x: scales ? 0 : to.minX - x)
            head(part)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(fill.mix(with: .white, by: min(1, part * 3)))
        .clipShape(shape)
        .background {
            // The button's own shadow becomes the card's.
            shape.fill(.white)
                .shadow(color: .ink.opacity(0.12 * (1 - part) + 0.06 * part), radius: 5 - 2 * part, y: 2)
                .shadow(color: .ink.opacity(0.18 * part), radius: 28, y: 24)
        }
        .offset(x: x, y: y + drop)
    }
}

extension View {
    /// Makes room at the bottom for a card that comes up there.
    func leaves(_ isGone: Bool, by distance: CGFloat) -> some View { modifier(Leaves(isGone: isGone, distance: distance)) }
}

private struct Leaves: ViewModifier {
    let isGone: Bool
    let distance: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: isGone && !reduceMotion ? distance : 0)
            .opacity(isGone && reduceMotion ? 0 : 1)
            .allowsHitTesting(!isGone)
            .accessibilityHidden(isGone)
    }
}
