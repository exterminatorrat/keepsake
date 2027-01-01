import SwiftUI

/// How far the panel is open, from 0 at its lowest height over 1 in the middle to 2 at full height.
struct PanelPhase {
    let value: CGFloat

    init(top: CGFloat, heights: Panel.Heights) {
        func part(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from - to > 1 ? min(1, max(0, (from - top) / (from - to))) : top <= to ? 1 : 0 }
        value = part(heights.low, heights.middle) + part(heights.middle, heights.full)
    }

    func between(_ low: CGFloat, _ middle: CGFloat, _ full: CGFloat) -> CGFloat {
        value <= 1 ? low + (middle - low) * value : middle + (full - middle) * (value - 1)
    }
}

/// What can be seen at which height.
enum PanelFade {
    /// Gone in the first tenth of the way up, before any name passes another.
    case strip
    /// Comes in when everyone is all but in place at the middle, and stays.
    case list
    /// Comes in the second half of the way to full height.
    case day
    /// Only around the middle.
    case middle
    /// A name on its way between the strip and its row. Halfway it would lie over the next face.
    case name
    case always

    func opacity(_ phase: PanelPhase) -> Double {
        let value = switch self {
        case .strip: 1 - phase.value / 0.1
        case .list: (phase.value - 0.88) / 0.12
        case .day: phase.value * 2 - 3
        case .middle: 1 - abs(phase.value - 1) * 3
        case .name: max(1 - phase.value / 0.14, (phase.value - 0.78) / 0.14)
        case .always: 1.0
        }
        return min(1, max(0, value))
    }
}

/// What the things that go along with the panel need to know about it.
@MainActor
struct PanelRide {
    let panel: Panel
    let heights: Panel.Heights
    /// With Reduce Motion nothing travels. The board of one height fades into the board of the next.
    let fixed: Panel.Stop?

    var top: CGFloat { fixed.map { heights[$0] } ?? panel.edge.top ?? heights[panel.stop] }
}

/// Moves something between its three places with the panel's edge, as a transform: it is never laid out again.
struct Riding: ViewModifier {
    let ride: PanelRide
    let low: CGPoint
    let middle: CGPoint
    let full: CGPoint
    /// How large it is at the lowest height, and above that.
    var scale: (low: CGFloat, list: CGFloat) = (1, 1)
    /// What stands in the strip goes sideways with it.
    var strip: GroupHand?
    /// How wide it is in the strip. Further out than that it only shows up in the list.
    var reach: CGFloat = 0
    var width: CGFloat = 0
    var fade = PanelFade.always

    func body(content: Content) -> some View {
        let x = low.x - (strip?.x ?? 0)
        let isAway = strip != nil && (x + reach < 0 || x > width)
        content
            .modifier(FadingWith(top: ride.top, heights: ride.heights, fade: isAway ? .list : fade))
            .modifier(Travel(top: ride.top, low: isAway ? middle : CGPoint(x: x, y: low.y), middle: middle, full: full, heights: ride.heights,
                             scale: (isAway ? scale.list : scale.low, scale.list)))
    }

    private struct Travel: ViewModifier, Animatable {
        var top: CGFloat
        var low: CGPoint
        var middle: CGPoint
        var full: CGPoint
        let heights: Panel.Heights
        let scale: (low: CGFloat, list: CGFloat)

        nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGPoint.AnimatableData, AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>>> {
            get { .init(top, .init(low.animatableData, .init(middle.animatableData, full.animatableData))) }
            set {
                top = newValue.first
                low.animatableData = newValue.second.first
                middle.animatableData = newValue.second.second.first
                full.animatableData = newValue.second.second.second
            }
        }

        func body(content: Content) -> some View {
            let phase = PanelPhase(top: top, heights: heights)
            content
                .scaleEffect(phase.between(scale.low, scale.list, scale.list), anchor: .topLeading)
                .offset(x: phase.between(low.x, middle.x, full.x), y: phase.between(low.y, middle.y, full.y))
        }
    }
}

private struct FadingWith: ViewModifier, Animatable {
    var top: CGFloat
    let heights: Panel.Heights
    let fade: PanelFade

    nonisolated var animatableData: CGFloat {
        get { top }
        set { top = newValue }
    }

    func body(content: Content) -> some View { content.opacity(fade.opacity(PanelPhase(top: top, heights: heights))) }
}

/// Shows something only at the heights it belongs to, and takes it from fingers and VoiceOver at the others.
struct Fading: ViewModifier {
    let ride: PanelRide
    let fade: PanelFade

    func body(content: Content) -> some View {
        let stop = ride.panel.nearest
        let isThere = switch fade {
        case .strip: stop == .low
        case .list: stop != .low
        case .day: stop == .full
        case .middle: stop == .middle
        case .name, .always: true
        }
        content
            .modifier(FadingWith(top: ride.top, heights: ride.heights, fade: fade))
            .allowsHitTesting(isThere)
            .accessibilityHidden(!isThere)
    }
}

/// The soft end of the list just above the tabs, as long as there is more of it.
struct ListFoot: View {
    let ride: PanelRide
    let tabBar: CGFloat
    private static let height: CGFloat = 24

    var body: some View {
        LinearGradient(colors: [.white.opacity(0), .white], startPoint: .top, endPoint: .bottom)
            .frame(height: Self.height)
            .modifier(Hanging(top: ride.top, heights: ride.heights, foot: tabBar - Self.height))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct Hanging: ViewModifier, Animatable {
        var top: CGFloat
        let heights: Panel.Heights
        let foot: CGFloat

        nonisolated var animatableData: CGFloat {
            get { top }
            set { top = newValue }
        }

        func body(content: Content) -> some View {
            content.opacity(PanelFade.middle.opacity(PanelPhase(top: top, heights: heights))).offset(y: foot - top)
        }
    }
}
