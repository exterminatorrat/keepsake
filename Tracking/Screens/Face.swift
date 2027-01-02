import SwiftUI

/// Someone's initial, standing on the ground in their color.
struct Face: View {
    let likeness: Likeness
    let size: CGFloat
    /// Dashed while their place is not current: paused, or last seen a while ago. The ring is around the face, not in it.
    var isDashed = false
    var badge: Badge?
    /// Only a disc and a letter.
    var isFlat = false
    /// In lists, where faces stand close together, the dashes go inside the face instead.
    var ring = Ring.none

    enum Ring { case none, inside }

    var body: some View {
        let color = likeness.color
        let hasGround = size >= 30 && !isFlat
        let font = Inter.font((size * 0.52).rounded(), 700)
        let line = (size * 0.73).rounded()
        let foot = hasGround ? line : (size + font.capHeight) / 2
        ZStack(alignment: .top) {
            color.avatar
            if hasGround { color.mid.frame(height: size - line).frame(maxHeight: .infinity, alignment: .bottom) }
            Text(likeness.initial).font(Font(font)).foregroundStyle(color.ink).fixedSize()
                .alignmentGuide(.top) { $0[.firstTextBaseline] - foot }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .overlay {
            if isDashed { DashedRing(size: size, color: color.ink) }
            if ring == .inside {
                Circle().inset(by: 0.75).stroke(color.ink, style: StrokeStyle(lineWidth: 1.5, dash: [4.5, 3.6]))
            }
        }
        .overlay(alignment: .topLeading) {
            if let badge { BadgeView(badge: badge, color: color.ink).position(Self.badge(size)) }
        }
        .accessibilityHidden(true)
    }

    /// The middle of the badge on a face of this size.
    static func badge(_ size: CGFloat) -> CGPoint {
        let middle = size - (size >= 56 ? 6 : 4)
        return CGPoint(x: middle, y: middle)
    }
}

/// Around a face whose place is not current.
struct DashedRing: View {
    /// Of the face.
    let size: CGFloat
    let color: Color
    /// As many as look right at this size, or always the same number for a ring that changes its size.
    var dashes: CGFloat?

    var body: some View {
        let radius = size / 2 + 2.25
        // Whole dashes only, so that the ring has no seam.
        let step = 2 * .pi * radius / (dashes ?? (size / 2 + 4).rounded())
        Circle().stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: [step * 0.58, step * 0.42]))
            .frame(width: radius * 2, height: radius * 2)
    }
}

/// What someone is doing, in the corner of their face.
enum Badge: Hashable, Sendable {
    case walking, running, cycling, driving, paused, lowBattery, needsAccess

    init?(_ movement: Movement) {
        switch movement {
        case .walking: self = .walking
        case .running: self = .running
        case .cycling: self = .cycling
        case .automotive: self = .driving
        case .stationary, .unknown: return nil
        }
    }

    fileprivate var symbol: (name: String, size: CGFloat) {
        switch self {
        case .walking: ("figure.walk", 13)
        case .running: ("figure.run", 12)
        case .cycling: ("bicycle", 10.5)
        case .driving: ("car.fill", 10.5)
        case .paused: ("pause.fill", 9.5)
        case .lowBattery: ("battery.25percent", 11)
        case .needsAccess: ("exclamationmark", 11)
        }
    }
}

struct BadgeView: View {
    let badge: Badge
    let color: Color

    var body: some View {
        let symbol = badge.symbol
        Image(systemName: symbol.name).font(.system(size: symbol.size, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(badge == .lowBattery || badge == .needsAccess ? .warning : color, in: .circle)
            .padding(2)
            .background(.white, in: .circle)
    }
}

/// Several people at once, each face over the one before.
struct FaceStack: View {
    let people: [Likeness]
    let size: CGFloat
    let step: CGFloat
    var border: CGFloat = 1
    var borderColor = Color.white

    var body: some View {
        HStack(spacing: step - size) {
            ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                Face(likeness: person, size: size - border * 2).padding(border).background(borderColor, in: .circle)
            }
        }
    }
}
