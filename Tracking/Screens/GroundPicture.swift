import SwiftUI

/// Everything a day's ground is drawn with: paths, hours and names, and what changes when one leg is chosen.
/// Made once for a day and a size, so a finger that goes along the ground only picks another leg.
struct GroundPicture: Equatable {
    /// A piece of the line along the edge.
    struct Line: Equatable, Identifiable {
        let id: Int
        let legs: Range<Int>
        let way: DayLine.Way
        let path: Path
        let style: StrokeStyle
        /// The same at full height, where the ground is lower and a face stands at the end of the line.
        var flat: (path: Path, style: StrokeStyle)?

        static func == (old: Line, new: Line) -> Bool { old.id == new.id && old.legs == new.legs && old.way == new.way && old.path == new.path && old.style == new.style }

        /// A chosen visit has a thick line, a chosen journey keeps its marks.
        func style(isChosen: Bool, isFlat: Bool = false) -> StrokeStyle {
            let style = isFlat ? flat?.style ?? style : style
            guard isChosen, way == .still else { return style }
            return StrokeStyle(lineWidth: 2 * style.lineWidth, lineCap: .round)
        }
    }

    struct Word: Equatable, Identifiable {
        enum Kind: Equatable { case hour, now, name }

        let id: Int
        let kind: Kind
        let text: String
        let middle: CGPoint
        let width: CGFloat

        func isClose(to other: Word) -> Bool {
            abs(middle.y - other.middle.y) < 9 && abs(middle.x - other.middle.x) < (width + other.width) / 2 + 10
        }

        /// Whether a name in the ground stands less than 8 from this hour, on any side.
        func crowds(_ name: Word, line: CGFloat) -> Bool {
            abs(middle.y - name.middle.y) < line + 8 && abs(middle.x - name.middle.x) < (width + name.width) / 2 + 8
        }
    }

    /// What a chosen leg adds: the light under it and its two hours.
    struct Light: Equatable {
        let column: Path
        let hours: [Word]
        /// The words that stand in the way of its hours.
        let hidden: Set<Int>
    }

    let ground: DayGround
    /// The lower edge of the scene.
    let bottom: CGFloat
    private(set) var earth = Path()
    /// Where nobody knows anything, it is only a shade of the ground.
    private(set) var pale: [CGRect] = []
    private(set) var lines: [Line] = []
    /// The dots from the last news to now.
    private(set) var silence: Line?
    private(set) var words: [Word] = []
    /// By the number of the leg.
    private(set) var lights: [Int: Light] = [:]

    /// One of several days under each other: finer lines up to the middle of a face, and no words.
    @MainActor
    init(lane ground: DayGround, bottom: CGFloat) {
        self.ground = ground
        self.bottom = bottom
        draw(to: ground.frame.width + 4, pen: 0.7, end: ground.frame.now)
    }

    /// `names` are those of the ground's stops. `hour` writes a time the way the day does.
    @MainActor
    init(_ ground: DayGround, bottom: CGFloat, scale: CGFloat, names: [String?], isSparse: Bool = false, hour: (Date) -> String) {
        self.ground = ground
        self.bottom = bottom
        let frame = ground.frame
        draw(to: frame.width + 4, pen: 1, end: frame.end)

        let line = 18 * scale, low = bottom - 9 - line / 2
        func width(_ text: String, _ weight: CGFloat) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: Inter.font(13 * scale, weight)]).width.rounded(.up)
        }
        func add(_ kind: Word.Kind, _ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
            words.append(Word(id: words.count, kind: kind, text: text, middle: CGPoint(x: x, y: y), width: width))
        }
        // Nothing stands closer to the edge than any other text. An hour that moved in for that goes if it would reach the next one.
        let margin = ScenePlan.margin
        var edge = CGFloat.infinity
        for mark in ground.hours(now: width("Now", 700), width: { width(hour($0.date), 500) }, onlyEnds: isSparse).reversed() {
            let text = hour(mark.date), wide = width(text, 500)
            let middle = min(frame.width - margin - wide / 2, max(margin + wide / 2, mark.middle(wide)))
            guard middle + wide / 2 + 8 <= edge else { continue }
            add(.hour, text, middle, low, wide)
            edge = middle - wide / 2
        }
        if !ground.isFinished { add(.now, "Now", frame.now, low, width("Now", 700)) }
        if !isSparse {
            for (stop, name) in zip(ground.stops, names) {
                guard let name else { continue }
                let wide = width(name, 400), middle = min(frame.width - margin - wide / 2, max(margin + wide / 2, stop.middle)), y = stop.from.y + 8 + line / 2
                // Still over its own piece of ground, and clear of the hours under it.
                let isInside = abs(middle - stop.middle) + (wide + 6) / 2 <= stop.width / 2
                let isFree = !words.contains { $0.kind != .name && abs($0.middle.x - middle) < ($0.width + wide) / 2 + 8 && $0.middle.y - y < line + 8 }
                if DayGround.holds(stop, name: wide), isInside, isFree { add(.name, name, middle, y, wide) }
            }
        }
        for part in ground.parts { lights[part.leg] = light(part, low, line, hour, width) }
    }

    private mutating func draw(to right: CGFloat, pen size: CGFloat, end: CGFloat) {
        func close(_ points: [CGPoint]) {
            guard let first = points.first, let last = points.last, last.x > first.x else { return }
            earth.addLines([CGPoint(x: first.x, y: bottom)] + points + [CGPoint(x: last.x, y: bottom)])
            earth.closeSubpath()
        }
        // The ground runs past both edges, and has a straight cut on either side of what nobody knows.
        var edge = [CGPoint(x: -4, y: ground.pieces.first?.from.y ?? ground.level)]
        for (index, piece) in ground.pieces.enumerated() {
            let isLast = index == ground.pieces.count - 1
            if piece.isMissing {
                close(edge)
                let from = index == 0 ? -4 : piece.from.x, to = isLast && ground.isFinished ? right : piece.to.x
                pale.append(CGRect(x: from, y: piece.from.y, width: to - from, height: bottom - piece.from.y))
                edge = isLast ? [] : [CGPoint(x: to, y: ground.pieces[index + 1].from.y)]
            } else {
                edge += DayThread(piece.points).points
            }
        }
        switch ground.end {
        case .here: if let last = edge.last { close(edge + [CGPoint(x: right, y: last.y)]) }
        case .lastSeen(let point), .paused(let point):
            if let last = edge.last { close(edge + [CGPoint(x: point.x, y: last.y)]) }
            pale.append(CGRect(x: point.x, y: point.y, width: right - point.x, height: bottom - point.y))
        }

        for (index, piece) in ground.pieces.enumerated() where !piece.isMissing {
            var points = piece.points
            let isLast = index == ground.pieces.count - 1
            if piece.way == .still {
                if index == 0 { points[0].x = -4 }
                if isLast, ground.end == .here { points[points.count - 1].x = ground.isFinished ? right : end }
            }
            let thread = DayThread(points), length = thread.length
            guard length > 0.5 else { continue }
            var style = DayPen.full(piece.way, over: length / size).times(size).open(over: length)
            // No mark is whole in a lane this narrow.
            if size < 1, piece.way != .still, length < 11 { style.dash = [] }
            // A pause or a hole in the day is a cut and not an end.
            var isCut = index > 0 && ground.pieces[index - 1].isMissing || !isLast && ground.pieces[index + 1].isMissing
            if isLast, case .paused = ground.end { isCut = true }
            if isCut, piece.way == .still { style.lineCap = .butt }
            var line = Line(id: index, legs: piece.legs, way: piece.way, path: thread.path, style: style)
            line.flat = flat(thread, piece.way, cap: style.lineCap, isLast: isLast && ground.end == .here && !ground.isFinished)
            // What moves lies over what stays.
            lines.insert(line, at: piece.way == .still ? 0 : lines.count)
        }
        if case .lastSeen(let point) = ground.end, ground.frame.now > point.x + 20 {
            let from = point.x + 12, path = Path { $0.addLines([CGPoint(x: from, y: point.y), CGPoint(x: ground.frame.now, y: point.y)]) }
            silence = Line(id: -1, legs: 0..<0, way: .unknown, path: path, style: DayPen.full(.unknown).times(size).style(over: ground.frame.now - from))
        }
    }

    private func flat(_ thread: DayThread, _ way: DayLine.Way, cap: CGLineCap, isLast: Bool) -> (path: Path, style: StrokeStyle) {
        var points = thread.points
        // The line ends under the middle of the face, or it would look out on the other side.
        if isLast, let last = points.last {
            if way == .still { points[points.count - 1].x = ground.frame.now } else if last.x < ground.frame.now { points.append(CGPoint(x: ground.frame.now, y: last.y)) }
        }
        let scale = DayPlan.flatRise / DayPlan.rise
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, ($1.1.y - $1.0.y) * scale) }
        var style = DayPen.full(way, over: length).open(over: length)
        style.lineCap = cap
        return (Path { $0.addLines(points) }, style)
    }

    private func light(_ part: DayGround.Part, _ low: CGFloat, _ line: CGFloat, _ hour: (Date) -> String, _ width: (String, CGFloat) -> CGFloat) -> Light {
        var points: [CGPoint] = []
        if let piece = ground.piece(of: part.leg) {
            var thread = DayThread(piece.points)
            thread.cut(from: part.from, to: part.to)
            points = thread.points
            // The way of someone who is still moving ends behind them, and the ground goes on.
            if let last = points.last, last.x < part.to { points.append(CGPoint(x: part.to, y: last.y)) }
        }
        let column = Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.addLines([CGPoint(x: first.x, y: bottom)] + points + [CGPoint(x: last.x, y: bottom)])
            path.closeSubpath()
        }
        var hours: [Word] = []
        // As far from the edge as all other text. What doesn't fit is in the title too.
        let margin = ScenePlan.margin
        let start = hour(part.start), end = hour(part.end), before = width(start, 700), after = width(end, 700)
        if part.from - 7 - before >= margin { hours.append(Word(id: -1, kind: .hour, text: start, middle: CGPoint(x: part.from - 7 - before / 2, y: low), width: before)) }
        let isNow = !ground.isFinished && part.leg == ground.parts.last?.leg && ground.end == .here
        if !isNow, part.to + 7 + after <= ground.frame.width - margin {
            hours.append(Word(id: -2, kind: .hour, text: end, middle: CGPoint(x: part.to + 7 + after / 2, y: low), width: after))
        }
        return Light(column: column, hours: hours, hidden: Set(words.filter { word in hours.contains { word.kind == .name ? $0.crowds(word, line: line) : $0.isClose(to: word) } }.map(\.id)))
    }

    /// Where the figure stands, and as who. Nobody knows where to put it during missing time.
    func stand(_ figure: Figure, on leg: Int?) -> (figure: Figure, left: CGFloat, feet: CGFloat)? {
        if case .lastSeen(let point) = ground.end, leg == nil || leg == ground.parts.last?.leg {
            // Someone last seen in the morning hasn't come from left of the screen.
            return (.standing, max(10, point.x - 35), point.y)
        }
        let isHere = leg == nil || leg.flatMap { ground.piece(of: $0) }?.isCurrent == true
        if isHere, !ground.isFinished { return (figure, ground.frame.width - figure.inset, ground.level) }
        let other: Figure = leg.flatMap { ground.piece(of: $0) }.map { Figure($0.way) } ?? .standing
        return ground.stand(on: leg, width: other.size.width).map { (other, $0.x - other.size.width / 2, $0.y) }
    }
}

/// How the ground of a day gets lower and flatter on the way to full height. Every point of it goes straight up.
struct GroundFold: Equatable, Sendable {
    /// Where the day began at the usual and at full height.
    let from: CGFloat
    let to: CGFloat
    let scale: CGFloat

    /// `part` is 0 at the usual and 1 at full height.
    func y(_ y: CGFloat, _ part: CGFloat) -> CGFloat { y + (to + (y - from) * scale - y) * part }
    /// How much lower a point is at full height.
    func drop(_ y: CGFloat) -> CGFloat { self.y(y, 1) - y }

    fileprivate func turn(_ part: CGFloat) -> CGAffineTransform {
        let down = 1 + (scale - 1) * part
        return CGAffineTransform(a: 1, b: 0, c: 0, d: down, tx: 0, ty: y(0, part))
    }

    /// A path of the ground on its way, which leaves its lines as thick as they are.
    struct Folded: Shape {
        let path: Path
        let fold: GroundFold?
        var part: CGFloat

        nonisolated var animatableData: CGFloat {
            get { part }
            set { part = newValue }
        }

        func path(in rect: CGRect) -> Path {
            guard let fold, part > 0 else { return path }
            return path.applying(fold.turn(min(1, part)))
        }
    }
}

/// The ground and the line along its edge, which is drawn by how someone got over it.
struct GroundView: View {
    let picture: GroundPicture
    let color: PersonColor
    var leg: Int?
    var fold: GroundFold?
    /// How much of the way to full height.
    var part: CGFloat = 0
    var isFlat = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            folded(picture.earth).fill(color.mid)
            ForEach(picture.pale.indices, id: \.self) { folded(Path(picture.pale[$0])).fill(color.mid.opacity(0.38)) }
            // Everything has its own level, or what goes would drop behind the ground at once.
            if let leg, let light = picture.lights[leg] { folded(light.column).fill(color.lit).id(leg).zIndex(1).transition(.opacity) }
            ForEach(picture.lines) { line in
                let isChosen = leg.map(line.legs.contains) ?? false
                folded(isFlat ? line.flat?.path ?? line.path : line.path)
                    .stroke(leg == nil || isChosen ? color.ink : color.faint, style: line.style(isChosen: isChosen, isFlat: isFlat)).zIndex(isChosen ? 3 : 2)
            }
            if let silence = picture.silence { folded(silence.path).stroke(leg == nil ? color.ink : color.faint, style: silence.style).zIndex(2) }
            if case .lastSeen(let point) = picture.ground.end {
                let ring = Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12))
                ZStack(alignment: .topLeading) {
                    ring.fill(.white)
                    ring.stroke(color.ink, lineWidth: 2.5)
                }
                .modifier(Unfolding(part: part, drop: fold?.drop(point.y) ?? 0))
                .zIndex(4)
            }
        }
    }

    private func folded(_ path: Path) -> GroundFold.Folded { .init(path: path, fold: fold, part: part) }
}

/// Moves, fades and shrinks something on the way to full height, without laying it out again.
struct Unfolding: ViewModifier, Animatable {
    /// 0 at the usual and 1 at full height, and beyond both for a panel that is.
    var part: CGFloat
    /// How much lower it is at full height.
    var drop: CGFloat = 0
    /// From here on it can't be seen anymore, or only then begins to be.
    var goes: CGFloat?
    var comes: CGFloat?
    var scale: CGFloat = 1

    nonisolated var animatableData: CGFloat {
        get { part }
        set { part = newValue }
    }

    func body(content: Content) -> some View {
        let part = min(1, max(0, part))
        content.scaleEffect(1 + (scale - 1) * part, anchor: .bottom)
            .opacity(goes.map { max(0, 1 - part / $0) } ?? comes.map { max(0, (part - $0) / (1 - $0)) } ?? 1)
            .offset(y: drop * part)
    }
}

extension AnyTransition {
    /// One thing for another in the same place: the old one is gone before the new one comes.
    static var swap: AnyTransition { .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.12))) }
}

/// The hours under the ground and the names in it.
struct GroundWords: View {
    let picture: GroundPicture
    var leg: Int?
    /// On the way to full height the hours stay at the foot of the scene, and the names go first.
    var fold: GroundFold?
    var drop: CGFloat = 0
    var part: CGFloat = 0

    var body: some View {
        let light = leg.flatMap { picture.lights[$0] }
        // The last leg of today is about now, so the word stays as it is.
        let isNow = leg == picture.ground.parts.last?.leg && !picture.ground.isFinished
        ZStack(alignment: .topLeading) {
            ForEach(picture.words) { word in
                let isName = word.kind == .name, isHidden = light?.hidden.contains(word.id) == true
                Text(word.text).inter(13, word.kind == .now ? 700 : word.kind == .hour ? 500 : 400, line: 18).fixedSize().position(word.middle)
                    .opacity(light == nil ? 1 : isHidden ? 0 : isName ? 0.7 : word.kind == .now && isNow ? 1 : 0.55)
                    // Out of the way before the hours of a leg come, and back only once those are gone.
                    .animation(isHidden ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2).delay(0.12), value: isHidden)
                    .modifier(Unfolding(part: part, drop: isName ? fold?.drop(word.middle.y) ?? 0 : drop, goes: isName ? 1.0 / 3 : nil))
            }
            if let leg, let light {
                ForEach(light.hours) { Text($0.text).inter(13, 700, line: 18).fixedSize().position($0.middle) }
                    .modifier(Unfolding(part: part, drop: drop))
                    .id(leg).zIndex(1).transition(.swap)
            }
        }
    }
}
