import SwiftUI

/// Where everything in the group's panel goes at each height.
/// Nothing is laid out again between two heights: rows and faces only move, grow and fade.
struct GroupPlan: Equatable {
    let width: CGFloat
    /// How much larger the reader's text is.
    var scale: CGFloat = 1
    let count: Int
    var hasNotice = false
    /// Large text leaves no room beside itself, so someone's state goes under their place.
    var isStacked = false
    /// Who stands somewhere with a name so long that it takes a second line.
    var long: Set<Int> = []

    static let margin: CGFloat = 16
    static let face: CGFloat = 48
    static let stripFace: CGFloat = 56
    /// The words start here, and the line of the day runs across them.
    static let textLeft: CGFloat = 80
    var textWidth: CGFloat { width - Self.textLeft - Self.margin }

    // MARK: The header

    /// The heading stands beside the plus, whose middle is here.
    static let heading: CGFloat = 32
    static let hours: CGFloat = 57
    private static let notice: CGFloat = 64

    // MARK: The rows

    private func pitch(_ stop: Panel.Stop) -> CGFloat { (isStacked ? 22 + 60 * scale : 26 + 42 * scale) + (stop == .full ? 20 : 0) }
    /// A line of a place.
    private var line: CGFloat { 20 * scale }

    /// From `count` on, this is where the list ends.
    func row(_ index: Int, _ stop: Panel.Stop) -> CGFloat {
        let first = stop == .full ? Self.hours + 18 * scale + 5 : isStacked ? 56 : 58
        return first + (hasNotice ? Self.notice : 0) + CGFloat(index) * pitch(stop) + CGFloat(long.count { $0 < index }) * line
    }

    /// The top of someone's words. With their day under them they stand a little higher.
    func words(_ index: Int, _ stop: Panel.Stop) -> CGFloat { row(index, stop) + (stop == .full ? 11 : isStacked ? 12 : 13) }
    /// The top of the line of their day, 12 high.
    func day(_ index: Int) -> CGFloat { row(index, .full) + pitch(.full) - 26 + (long.contains(index) ? line : 0) }
    var rowHeight: CGFloat { pitch(.full) }

    // MARK: The strip

    /// Two people share the width, with their words beside them.
    var isPair: Bool { count <= 2 }
    /// The strip has room for a little larger text, not for the largest.
    var stripScale: CGFloat { min(scale, 1.15) }
    var stripPitch: CGFloat {
        if isPair { return (width - 16) / 2 }
        // From the sixth on, a part of the next one shows that there is more.
        return count <= 5 ? (width - Self.margin * 2 - Self.stripFace) / CGFloat(count - 1) : (width - 35) / 5
    }
    var stripTop: CGFloat { isPair ? 84 : 68 }
    var stripWidth: CGFloat { max(width, Self.margin * 2 + CGFloat(count - 1) * stripPitch + Self.stripFace) }

    /// The upper left corner of someone's face.
    func face(_ index: Int, _ stop: Panel.Stop) -> CGPoint {
        switch stop {
        case .low: CGPoint(x: Self.margin + CGFloat(index) * stripPitch, y: stripTop)
        case .middle: CGPoint(x: Self.margin, y: row(index, stop) + (isStacked ? 12 : 10))
        case .full: CGPoint(x: Self.margin, y: row(index, stop) + 8)
        }
    }

    /// The upper left corner of their name, which is this wide in a row.
    func name(_ index: Int, _ stop: Panel.Stop, width: CGFloat) -> CGPoint {
        guard stop == .low else { return CGPoint(x: Self.textLeft, y: words(index, stop)) }
        let face = face(index, .low)
        if isPair { return CGPoint(x: face.x + 70, y: face.y + 7) }
        return CGPoint(x: face.x + Self.stripFace / 2 - width * nameScale(width) / 2, y: face.y + 64)
    }

    /// A name is 17 in a row and 15 in the strip, or less where it would reach the next one.
    func nameScale(_ width: CGFloat) -> CGFloat {
        let size = (isPair ? 1 : 15.0 / 17) * stripScale / scale
        let room = isPair ? stripPitch - 70 - 12 : stripPitch - 4
        return max(0.6, min(size, room / max(1, width)))
    }
}
