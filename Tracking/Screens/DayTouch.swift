import CoreGraphics
import Foundation

/// A finger on the ground of a whole day goes from leg to leg, and the figure stands where the leg is.
extension DayGround {
    /// How far past a border a finger has to be before the next leg is chosen, so that one resting on it doesn't flicker.
    static let slack: CGFloat = 6
    /// The figure stays this far from both edges of the screen.
    static let edge: CGFloat = 24

    /// The leg under a finger. `chosen` is the one it was on before, which holds on for a little longer.
    /// Past both edges it is the first and the last leg. Nil only for a day without any.
    func leg(at x: CGFloat, chosen: Int? = nil) -> Int? {
        if let chosen, let index = parts.firstIndex(where: { $0.leg == chosen }) {
            // A third of a narrow neighbor at most, or it could never be reached.
            func slack(_ index: Int) -> CGFloat { parts.indices.contains(index) ? min(Self.slack, parts[index].width / 3) : .infinity }
            if x >= parts[index].from - slack(index - 1), x <= parts[index].to + slack(index + 1) { return chosen }
        }
        return (parts.first { x < $0.to } ?? parts.last)?.leg
    }

    /// Where a leg lies, for its light on the ground.
    func part(of leg: Int) -> Part? { parts.first { $0.leg == leg } }

    /// The piece that draws a leg. Short journeys right after each other can share one.
    func piece(of leg: Int) -> Piece? { pieces.first { $0.legs.contains(leg) } }

    /// The leg before or after another one, for VoiceOver's swipe up and down. Nil where the ground ends.
    func leg(_ steps: Int, from leg: Int) -> Int? {
        guard let index = parts.firstIndex(where: { $0.leg == leg }), parts.indices.contains(index + steps) else { return nil }
        return parts[index + steps].leg
    }

    /// Where the figure's feet are: in the middle of a leg, and for the whole day at Now or at the last place.
    func stand(on leg: Int? = nil) -> CGPoint {
        guard let leg, let part = self.part(of: leg), piece(of: leg)?.isCurrent != true else {
            guard isFinished, let last = parts.last else { return CGPoint(x: frame.now, y: level) }
            return stand(at: max(frame.now, last.middle))
        }
        return stand(at: part.middle)
    }

    private func stand(at x: CGFloat) -> CGPoint {
        let x = min(frame.width - Self.edge, max(Self.edge, x))
        return CGPoint(x: x, y: height(at: x))
    }

    /// How high the ground is at a place, along the same curve that is drawn.
    func height(at x: CGFloat) -> CGFloat {
        guard let piece = pieces.last(where: { $0.from.x <= x }) ?? pieces.first else { return frame.base }
        let points = DayThread(piece.points).points
        guard let after = points.firstIndex(where: { $0.x >= x }) else { return piece.to.y }
        guard after > 0 else { return piece.from.y }
        let a = points[after - 1], b = points[after]
        return b.x > a.x ? a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x) : b.y
    }
}

extension DayList {
    /// The row a finger on the ground is on, and the one to hand back with the next move of the finger.
    func row(at x: CGFloat, on ground: DayGround, chosen: Row.ID? = nil) -> Row? {
        ground.leg(at: x, chosen: chosen.flatMap { row($0)?.leg }).flatMap { row(leg: $0) }
    }

    /// The row before or after another one on the ground.
    func row(_ steps: Int, from id: Row.ID) -> Row? { row(id).flatMap { row(leg: $0.leg + steps) } }
}
