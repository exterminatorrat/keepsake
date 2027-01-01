import SwiftUI

extension DayLine.Drawing {
    /// Level at both ends of every piece, so that each one runs on into the next.
    fileprivate static func join(_ points: [CGPoint], in path: inout Path) {
        for (a, b) in zip(points, points.dropFirst()) {
            if a.y == b.y { path.addLine(to: b); continue }
            let middle = (a.x + b.x) / 2
            path.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
        }
    }
}

/// The ground under the line, down to the lower edge. It ends where nothing more is known.
struct DayGroundShape: Shape {
    let drawing: DayLine.Drawing

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let strokes = drawing.isOpen ? drawing.strokes.dropLast() : drawing.strokes[...]
        guard let first = strokes.first?.points.first, let last = strokes.last?.points.last else { return path }
        path.move(to: CGPoint(x: first.x, y: rect.height))
        path.addLine(to: first)
        for stroke in strokes {
            if let start = stroke.points.first { path.addLine(to: start) }
            DayLine.Drawing.join(stroke.points, in: &path)
        }
        path.addLine(to: CGPoint(x: last.x, y: rect.height))
        path.closeSubpath()
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

/// How each way of getting somewhere is drawn.
private struct DayPen {
    let width: CGFloat
    /// The length of a dash between its two round ends, and of the gap after it. Nil for a full line.
    var dash: (on: CGFloat, off: CGFloat)?

    /// Dots walk, short dashes run, long dashes cycle, a full line drives, a thin one stays.
    init(_ way: DayLine.Way, isLarge: Bool) {
        switch way {
        case .still: width = isLarge ? 2.5 : 2
        case .walking: (width, dash) = isLarge ? (5, (0, 8)) : (3, (0, 5))
        case .running: (width, dash) = isLarge ? (5, (5, 8)) : (3, (3.5, 5))
        case .cycling: (width, dash) = isLarge ? (5, (11, 8)) : (3, (7, 5))
        case .driving: width = isLarge ? 5.5 : 3.5
        case .unknown: (width, dash) = isLarge ? (3, (0, 7)) : (2, (0, 5))
        }
    }

    /// The gaps give a little, so that a dot or a dash stands at both ends.
    func style(over length: CGFloat) -> StrokeStyle {
        var style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        guard let dash else { return style }
        let on = max(0.01, dash.on)
        let count = max(2, ((length + dash.off) / (on + dash.off)).rounded())
        style.dash = [on, max(0.5, (length - count * on) / (count - 1) - 0.001)]
        return style
    }
}

/// A curve as short straight pieces, which can be measured and cut.
private struct DayThread {
    private(set) var points: [CGPoint]

    init(_ stroke: DayLine.Drawing.Stroke) {
        points = Array(stroke.points.prefix(1))
        for (a, b) in zip(stroke.points, stroke.points.dropFirst()) {
            if a.y == b.y { points.append(b); continue }
            for step in 1...24 {
                let t = CGFloat(step) / 24, rest = 1 - t
                let sway = 3 * rest * t * (a.x + b.x) / 2
                points.append(CGPoint(x: rest * rest * rest * a.x + sway + t * t * t * b.x, y: a.y + (b.y - a.y) * t * t * (3 - 2 * t)))
            }
        }
    }

    var length: CGFloat { zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }

    /// Takes off what lies outside of two places across.
    mutating func cut(from start: CGFloat, to end: CGFloat) {
        func between(_ a: CGPoint, _ b: CGPoint, _ x: CGFloat) -> CGPoint { CGPoint(x: x, y: a.y + (b.y - a.y) * (x - a.x) / max(0.001, b.x - a.x)) }
        guard let first = points.first, let last = points.last, last.x > first.x, end > start else { points = []; return }
        var kept: [CGPoint] = []
        for (a, b) in zip(points, points.dropFirst()) where b.x > start && a.x < end && b.x > a.x {
            if kept.isEmpty { kept.append(a.x < start ? between(a, b, start) : a) }
            kept.append(b.x > end ? between(a, b, end) : b)
        }
        points = kept
    }

    var path: Path { Path { $0.addLines(points) } }
}

/// The whole line in someone's color, ending in a dot while they are there and in a ring where they were last seen.
struct DayLineView: View {
    let drawing: DayLine.Drawing
    let color: Color
    var isLarge = false

    var body: some View {
        // Plain shapes, because a Canvas holds up the sheet on its way when it is drawn for the first time.
        GeometryReader { proxy in
            let marks = marks(in: proxy.size)
            ZStack(alignment: .topLeading) {
                ForEach(marks.indices, id: \.self) { index in
                    if let style = marks[index].style {
                        marks[index].path.stroke(marks[index].color, style: style)
                    } else {
                        marks[index].path.fill(marks[index].color)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// A line in its style, or something filled.
    private struct Mark {
        let path: Path
        let color: Color
        var style: StrokeStyle?
    }

    private func marks(in size: CGSize) -> [Mark] {
        let dot: CGFloat = isLarge ? 12 : 7
        let end = drawing.end.map { CGPoint(x: min($0.x, size.width - dot / 2), y: $0.y) }
        let hasDot = end != nil && !drawing.isPaused
        func isBroken(_ index: Int) -> Bool { drawing.strokes.indices.contains(index) && DayPen(drawing.strokes[index].way, isLarge: isLarge).dash != nil }

        func mark(_ index: Int) -> Mark? {
            let stroke = drawing.strokes[index], pen = DayPen(stroke.way, isLarge: isLarge)
            guard var start = stroke.points.first?.x, var stop = stroke.points.last?.x else { return nil }
            // Dots and dashes stand a little apart from what comes before and after.
            if isBroken(index) != isBroken(index - 1), index > 0 { start += 2.5 }
            if isBroken(index) != isBroken(index + 1), index < drawing.strokes.count - 1 { stop -= 2.5 }
            if hasDot, let end, stop > end.x - dot, start < end.x { stop = pen.dash == nil ? end.x : end.x - dot / 2 - 3 - pen.width / 2 }
            var thread = DayThread(stroke)
            thread.cut(from: start, to: stop)
            let length = thread.length
            guard length > 0 else { return nil }
            if pen.dash != nil, length < 2 {
                // Too short for two dots.
                return Mark(path: circle(around: thread.points[thread.points.count / 2], pen.width), color: color)
            }
            return Mark(path: thread.path, color: color.opacity(stroke.way == .still ? 0.7 : 1), style: pen.style(over: length))
        }
        let order = drawing.strokes.indices
        var marks = order.filter { drawing.strokes[$0].way == .still }.compactMap(mark) + order.filter { drawing.strokes[$0].way != .still }.compactMap(mark)

        guard let end else { return marks }
        if drawing.isPaused {
            // Nothing more is shared, which is not the same as nothing happened.
            guard end.x + 7 < size.width else { return marks }
            let rest = Path { $0.addLines([CGPoint(x: end.x + 7, y: size.height), CGPoint(x: size.width, y: size.height)]) }
            return marks + [Mark(path: rest, color: .hairline, style: StrokeStyle(lineWidth: 1))]
        }
        marks.append(Mark(path: circle(around: end, dot), color: drawing.isOpen ? .white : color))
        if drawing.isOpen {
            let line: CGFloat = isLarge ? 2.5 : 1.5
            marks.append(Mark(path: circle(around: end, dot - line), color: color, style: StrokeStyle(lineWidth: line)))
        }
        return marks
    }

    private func circle(around middle: CGPoint, _ width: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: middle.x - width / 2, y: middle.y - width / 2, width: width, height: width))
    }
}
