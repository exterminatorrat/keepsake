import SwiftUI

/// Someone's face on the map, on a small pointer whose tip is where they are.
struct MapPin: View {
    enum Size: CGFloat, Sendable {
        case usual = 52, chosen = 84
        /// Everyone on a small phone, where a family that lives close together would cover each other.
        case snug = 40
        /// Everyone else while one person is open.
        case others = 36
        /// On the route of a whole day, which matters more there than the face.
        case day = 44

        /// Every size is the same drawing.
        var scale: CGFloat { rawValue / 52 }
        /// From the middle of the circle down to the tip.
        var rise: CGFloat { self == .day ? 30 : 33.2 * scale }
        /// From the middle of the circle to the far edge of a badge, which keeps its own size.
        var reach: CGFloat { 20 * scale + 13 }
    }

    let likeness: Likeness
    let size: Size
    let isLive: Bool
    let badge: Badge?

    var body: some View {
        let scale = size.scale, isChosen = size == .chosen || size == .day
        let ring: CGFloat = size == .day ? 2.5 : 3, gap: CGFloat = size == .day ? 1.5 : 3, isBroken = isChosen && !isLive
        ZStack(alignment: .top) {
            Outline().fill(isChosen ? likeness.color.ink : .white)
            if isChosen {
                Circle().fill(.white).padding(isBroken ? 0 : ring)
                    // Twenty whole dashes go around.
                    .overlay { if isBroken { Circle().inset(by: ring / 2).stroke(likeness.color.ink, style: StrokeStyle(lineWidth: ring, dash: size == .day ? [3.9, 2.617] : [7.5, 5.2235])) } }
                    .frame(height: size.rawValue)
            }
            Face(likeness: likeness, size: size.rawValue - 2 * (ring + (isChosen ? gap : 0)), isDashed: !isLive && !isChosen, isFlat: size == .others)
                .frame(width: size.rawValue, height: size.rawValue)
        }
        .frame(width: size.rawValue, height: size.rawValue / 2 + size.rise)
        .shade(0x17172F, 0.22, y: 2, blur: 5)
        .overlay(alignment: .topLeading) {
            if let badge, size != .others, size != .day {
                BadgeView(badge: badge, color: likeness.color.ink).position(x: 46 * scale, y: 46 * scale)
            }
        }
    }

    /// A circle that runs softly into its tip, drawn 52 wide.
    private struct Outline: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = rect.width / 52
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale) }
            return Path { path in
                path.addArc(center: point(26, 26), radius: 26 * scale, startAngle: .degrees(109.1), endAngle: .degrees(70.9), clockwise: false)
                path.addCurve(to: point(27.5, 58.2), control1: point(31.3, 52.7), control2: point(28.9, 55.4))
                path.addQuadCurve(to: point(24.5, 58.2), control: point(26, 60.2))
                path.addCurve(to: point(17.5, 50.57), control1: point(23.1, 55.4), control2: point(20.7, 52.7))
                path.closeSubpath()
            }
        }
    }
}
