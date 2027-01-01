import CoreGraphics
import Foundation

/// Someone's day as the ground they stand on: a flat piece for each stop, a slope for each journey.
/// Time runs from left to right and the person stands at Now. Made once from a day, without any view.
struct DayGround: Equatable, Sendable {
    /// Where the ground lies in its scene.
    struct Frame: Equatable, Sendable {
        /// The width of the whole scene.
        var width: CGFloat
        /// The height at which the day began, from the top.
        var base: CGFloat
        /// How much higher the farthest place of the day is.
        var rise: CGFloat

        /// Now stands over the middle of the figure.
        var now: CGFloat { width - 46 }
        /// The line of someone who stays ends where the figure's feet do.
        var end: CGFloat { now + 10 }
    }

    struct Piece: Equatable, Sendable {
        let way: DayLine.Way
        /// Two points, or three when a journey went farther out than both its ends.
        var points: [CGPoint]
        /// What they are doing right now.
        var isCurrent = false

        var from: CGPoint { points[0] }
        var to: CGPoint { points[points.count - 1] }
        var width: CGFloat { to.x - from.x }
    }

    struct Stop: Equatable, Sendable {
        let place: DayJournal.Point
        let from: CGPoint
        let width: CGFloat
        var middle: CGFloat { from.x + width / 2 }
    }

    /// An hour to write under the ground.
    struct Mark: Equatable, Sendable {
        let date: Date
        let x: CGFloat
    }

    enum End: Equatable, Sendable {
        case here
        /// The last news came from here. What follows is not known.
        case lastSeen(CGPoint)
        /// Sharing stopped here.
        case paused(CGPoint)
    }

    let frame: Frame
    private(set) var pieces: [Piece] = []
    private(set) var stops: [Stop] = []
    private(set) var marks: [Mark] = []
    private(set) var end = End.here
    /// How high the ground is where the person stands.
    private(set) var level: CGFloat

    /// No narrower than this, or a short walk would be a tick.
    static let journey: CGFloat = 14, gap: CGFloat = 72, stop: CGFloat = 16
    /// What has to be seen of the way behind the figure.
    static let behind: CGFloat = 44
    /// The air between the line and the figure's back.
    static let air: CGFloat = 6

    /// Flat ground, for someone without a day to show.
    init(in frame: Frame) {
        self.frame = frame
        level = frame.base
    }

    init(_ line: DayLine, now: Date, ending: DayLine.Ending = .now, figure: Figure, in frame: Frame, calendar: Calendar) {
        self.init(in: frame)
        let limit = switch ending {
        case .now: now
        case .lastSeen(let date), .paused(let date): min(date, now)
        }
        let begin = Self.begin(line, now: now, calendar: calendar)
        let total = now.timeIntervalSince(begin), even = frame.now / max(1, total)
        var legs = line.legs.filter { $0.end > begin && $0.start < limit }
        guard total > 0, let last = legs.last else {
            // Without a day there is still the minute after which nothing is known.
            let cut = CGPoint(x: min(frame.now - Self.gap, max(0, even * limit.timeIntervalSince(begin))), y: level)
            switch ending {
            case .now: break
            case .lastSeen: end = .lastSeen(cut)
            case .paused: end = .paused(cut)
            }
            return
        }
        if ending == .now || last.end > limit {
            legs[legs.count - 1] = .init(way: last.way, start: last.start, end: limit, meters: last.meters, place: last.place)
        }

        var spans = legs.enumerated().map { index, leg in
            // The day begins where its first place does, not in the middle of nothing.
            let start = index == 0 ? begin : max(begin, legs[index - 1].end), end = index + 1 < legs.count ? max(leg.end, begin) : limit
            return Span(leg: leg, width: even * max(0, end.timeIntervalSince(start)), isCurrent: ending == .now && index == legs.count - 1)
        }
        let back = frame.width - figure.inset
        // Time after the last news has no leg of its own.
        let after = ending == .now ? 0 : even * now.timeIntervalSince(limit)
        let silence = ending == .now ? nil : Span(leg: nil, width: after)
        if let silence { spans.append(silence) }
        func least(_ span: Span) -> CGFloat {
            guard let leg = span.leg else { return ending == .now ? 0 : Self.gap }
            switch leg.way {
            case .still: return min(span.width, Self.stop)
            case .unknown where !span.isCurrent: return Self.gap
            default: return span.isCurrent ? frame.now - (back - Self.behind) : Self.journey
            }
        }
        while spans.reduce(0, { $0 + least($1) }) > frame.now, let fewer = Self.joined(spans) { spans = fewer }
        let widths = Self.widths(spans.map(\.width), least: spans.map(least), isStop: spans.map { $0.leg?.way == .still })

        let farthest = max(500, spans.flatMap { $0.leg?.meters ?? [] }.max() ?? 0)
        func y(_ meters: Double) -> CGFloat { frame.base - frame.rise * sqrt(max(0, meters) / farthest) }
        var x: CGFloat = 0
        for (index, span) in spans.enumerated() {
            defer { x += widths[index] }
            guard let leg = span.leg else { continue }
            var right = x + widths[index]
            if leg.way != .still {
                if x > 0 { marks.append(Mark(date: leg.start, x: x)) }
                if span.isCurrent { right = back - Self.air }
            }
            let count = CGFloat(max(1, leg.meters.count - 1))
            let points = leg.meters.enumerated().map { CGPoint(x: x + (right - x) * CGFloat($0) / count, y: y($1)) }
            pieces.append(Piece(way: leg.way, points: points, isCurrent: span.isCurrent))
            level = points.last?.y ?? level
            // The place someone is at now already stands above the ground.
            if let place = leg.place, !span.isCurrent { stops.append(Stop(place: place, from: points[0], width: widths[index])) }
        }
        let cut = CGPoint(x: x - (silence == nil ? 0 : widths[widths.count - 1]), y: level)
        switch ending {
        case .now: break
        case .lastSeen: end = .lastSeen(cut)
        case .paused: end = .paused(cut)
        }
        if ending != .now { marks.append(Mark(date: limit, x: cut.x)) }
    }

    /// Six in the morning, or the hour before someone was out earlier than that.
    static func begin(_ line: DayLine, now: Date, calendar: Calendar) -> Date {
        let midnight = calendar.startOfDay(for: now)
        let six = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: now) ?? midnight
        let first = min(line.departure ?? now, now.addingTimeInterval(-3600))
        guard first < six else { return six }
        return max(midnight, calendar.dateInterval(of: .hour, for: first)?.start ?? first)
    }

    // MARK: Widths

    /// A leg and the width its time takes. Without a leg it is the time after the last news.
    private struct Span {
        let leg: DayLine.Leg?
        let width: CGFloat
        var isCurrent = false
    }

    /// Whatever is too narrow takes the rest from the nearest stop, the earlier one first, and then from the next.
    static func widths(_ even: [CGFloat], least: [CGFloat], isStop: [Bool]) -> [CGFloat] {
        var widths = even
        let narrow = even.indices.filter { even[$0] < least[$0] - 0.001 }
        for index in narrow.reversed() {
            var missing = least[index] - widths[index]
            widths[index] = least[index]
            let others = even.indices.filter { $0 != index }.sorted { (abs($0 - index), $0) < (abs($1 - index), $1) }
            for other in others.filter({ isStop[$0] }) + others.filter({ !isStop[$0] }) where missing > 0.001 {
                let some = min(missing, max(0, widths[other] - least[other]))
                widths[other] -= some
                missing -= some
            }
        }
        // More than there is room for, which joining leaves only on a very narrow screen.
        let sum = widths.reduce(0, +), room = even.reduce(0, +)
        return sum > room + 0.01 && sum > 0 ? widths.map { $0 * room / sum } : widths
    }

    /// The two journeys with the least time between them become one. Nil when there are no two left.
    private static func joined(_ spans: [Span]) -> [Span]? {
        func isPast(_ index: Int) -> Bool {
            guard spans.indices.contains(index), let leg = spans[index].leg else { return false }
            return leg.way != .still && !spans[index].isCurrent
        }
        let pairs = spans.indices.compactMap { index -> (first: Int, last: Int, width: CGFloat)? in
            guard isPast(index) else { return nil }
            if isPast(index + 1) { return (index, index + 1, 0) }
            return isPast(index + 2) ? (index, index + 2, spans[index + 1].width) : nil
        }
        guard let pair = pairs.min(by: { $0.width < $1.width }), let a = spans[pair.first].leg, let b = spans[pair.last].leg else { return nil }
        let isLonger = a.end.timeIntervalSince(a.start) >= b.end.timeIntervalSince(b.start)
        let leg = DayLine.Leg(way: isLonger ? a.way : b.way, start: a.start, end: b.end, meters: [a.meters.first ?? 0, b.meters.last ?? 0], place: nil)
        var fewer = spans
        fewer.replaceSubrange(pair.first...pair.last, with: [Span(leg: leg, width: spans[pair.first...pair.last].reduce(0) { $0 + $1.width })])
        return fewer
    }

    // MARK: Words

    /// Which hours have room, counted from Now backward. `width` measures an hour as it is written.
    func hours(now: CGFloat, width: (Mark) -> CGFloat, onlyEnds: Bool = false) -> [Mark] {
        var edge = frame.now - now / 2, shown: [Mark] = []
        for mark in (onlyEnds ? Array(marks.prefix(1)) : marks).reversed() {
            let half = width(mark) / 2
            guard mark.x + half + 12 <= edge, mark.x - half >= 4 else { continue }
            shown.append(mark)
            edge = mark.x - half
        }
        return shown.reversed()
    }

    /// Whether a stop is wide enough for the name of its place.
    static func holds(_ stop: Stop, name: CGFloat) -> Bool { stop.width >= gap && name + 8 <= stop.width }
}
