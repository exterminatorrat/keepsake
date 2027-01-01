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
        /// Nobody knows this part of a whole day. It is flat and has no line, only pale ground.
        var isMissing = false
        /// The legs of a whole day that it stands for. More than one where journeys had to be drawn together.
        var legs = 0..<0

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

    /// Where one leg of a whole day lies. The parts follow each other without a gap.
    struct Part: Equatable, Sendable {
        /// The same number as in the day's list and line.
        let leg: Int
        let from: CGFloat
        let to: CGFloat
        /// The time between those two edges.
        let start: Date
        let end: Date

        var middle: CGFloat { (from + to) / 2 }
        var width: CGFloat { to - from }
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
    /// One for each leg of a whole day that is on the ground. Empty for a person's ground until now.
    private(set) var parts: [Part] = []
    /// A day that is over runs to 24:00 at the right edge. Nobody stands at Now.
    private(set) var isFinished = false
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

    // MARK: A whole day

    /// Someone's whole day from edge to edge: until now, or to 24:00 once it is over.
    /// Heights follow the person's ground: the farthest place is highest, and a quarter of the way out is half as high.
    ///
    /// Widths are the real length of each leg. A journey that would be too narrow for three whole marks of its line gets
    /// as much as they need, and all visits give that up together, each in proportion to its length.
    init(_ list: DayList, figure: Figure = .standing, in frame: Frame, from: Date? = nil) {
        self.init(list, figure: figure, in: frame, begin: from ?? Self.begin(list))
    }

    /// One of several days under each other. They share one scale, so here nothing is wider than its time.
    /// The line ends at Now, where a face stands on it.
    init(lane list: DayList, in frame: Frame, from: Date) {
        self.init(list, figure: nil, in: frame, begin: from)
    }

    private init(_ list: DayList, figure: Figure?, in frame: Frame, begin: Date) {
        self.init(in: frame)
        let span = list.span, limit = list.limit, all = list.line.legs, isLane = figure == nil
        isFinished = span.isFinished
        let room = isFinished ? frame.width : frame.now
        let total = span.limit.timeIntervalSince(begin), even: CGFloat = room / max(1, total)
        let shown = all.indices.filter { all[$0].end > begin && all[$0].start < limit }
        func finish(at x: CGFloat) {
            let cut = CGPoint(x: x, y: level)
            switch list.ending {
            case .now: break
            case .lastSeen: end = .lastSeen(cut)
            case .paused: end = .paused(cut)
            }
        }
        guard total > 0, let first = shown.first, let last = shown.last else {
            finish(at: max(0, min(isLane ? frame.now : frame.now - Self.gap, even * limit.timeIntervalSince(begin))))
            return
        }

        // Where the day is another one, as in another time zone, the ground stays empty until its midnight.
        let opening = max(begin, span.start)
        var spans = shown.map { index -> Span in
            let leg = all[index], isMissing = list.row(leg: index)?.sort == .missing
            let start = index == first ? opening : max(opening, all[index - 1].end), end = index == last ? limit : max(opening, leg.end)
            // Nobody knows the way during missing time, so the ground doesn't say anything about it either.
            let before: Double = index == 0 ? leg.meters.first ?? 0 : all[index - 1].meters.last ?? 0
            let meters: [Double] = isMissing ? [before, before] : leg.meters.count == 1 ? leg.meters + leg.meters : leg.meters
            return Span(leg: DayLine.Leg(way: leg.way, start: start, end: end, meters: meters, place: leg.place),
                        width: even * max(0, end.timeIntervalSince(start)), isCurrent: list.isLive && index == last, isMissing: isMissing, legs: index..<(index + 1))
        }
        let times = spans.map { (leg: $0.legs.lowerBound, start: $0.leg?.start ?? limit, end: $0.leg?.end ?? limit) }
        let back = frame.width - (figure?.inset ?? 0), silence: CGFloat = even * span.limit.timeIntervalSince(limit)
        let isOpen = list.ending != .now
        if isOpen { spans.append(Span(leg: nil, width: silence)) }
        func least(_ span: Span) -> CGFloat {
            guard let leg = span.leg else { return Self.gap }
            if span.isMissing { return Self.missing }
            guard leg.way != .still else { return min(Self.stop, max(Self.visit, span.width)) }
            // The line of someone on the way ends at their back, and three marks have to show before that.
            if span.isCurrent { return frame.now - back + max(Self.behind, Self.air + Self.marks(leg.way)) }
            return max(Self.marks(leg.way), span.legs.count > 1 ? Self.visit * CGFloat(span.legs.count) : 0)
        }
        let widths: [CGFloat]
        if isLane { widths = spans.map(\.width) } else {
            while spans.reduce(0, { $0 + least($1) }) > room, let fewer = Self.joined(spans, evenly: true) { spans = fewer }
            widths = Self.shared(spans.map(\.width), least: spans.map(least), isStop: spans.map { $0.leg?.way == .still })
        }

        let farthest = max(500, spans.flatMap { $0.leg?.meters ?? [] }.max() ?? 0)
        func y(_ meters: Double) -> CGFloat { frame.base - frame.rise * sqrt(max(0, meters) / farthest) }
        var x: CGFloat = even * max(0, opening.timeIntervalSince(begin))
        for (index, span) in spans.enumerated() {
            guard let leg = span.leg else { continue }
            let next = x + widths[index], isMoving = leg.way != .still && !span.isMissing
            if isMoving, x > 0 { marks.append(Mark(date: max(opening, all[span.legs.lowerBound].start), x: x)) }
            let right = span.isCurrent && isMoving && !isLane ? back - Self.air : next
            let count = CGFloat(max(1, leg.meters.count - 1))
            let points = leg.meters.enumerated().map { CGPoint(x: x + (right - x) * CGFloat($0) / count, y: y($1)) }
            pieces.append(Piece(way: leg.way, points: points, isCurrent: span.isCurrent, isMissing: span.isMissing, legs: span.legs))
            level = points.last?.y ?? level
            if let place = leg.place, !span.isCurrent { stops.append(Stop(place: place, from: points[0], width: widths[index])) }
            // Legs that are drawn together still have their own share of it, by time and with room for a finger.
            let inside = times.filter { span.legs.contains($0.leg) }, seconds = max(1, leg.end.timeIntervalSince(leg.start))
            let shares = Self.shared(inside.map { widths[index] * max(0, $0.end.timeIntervalSince($0.start)) / seconds },
                                     least: inside.map { _ in min(Self.visit, widths[index] / CGFloat(inside.count)) }, isStop: inside.map { _ in true })
            var left = x
            for (number, time) in inside.enumerated() {
                let right = number + 1 < inside.count ? left + shares[number] : next
                parts.append(Part(leg: time.leg, from: left, to: right, start: time.start, end: time.end))
                left = right
            }
            x = next
        }
        finish(at: x)
        if isOpen { marks.append(Mark(date: limit, x: x)) }
        // A day without a departure still needs something that says how time runs.
        if list.isQuiet, !isOpen {
            marks = [6, 12, 18].compactMap { hour -> Mark? in
                guard let date = span.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: span.start), let x = self.x(of: date) else { return nil }
                return Mark(date: date, x: x)
            }
        }
    }

    /// When the ground of a day begins, by the same rule for its person, its page and its lane.
    static func begin(_ list: DayList) -> Date {
        begin(list.line, now: list.span.isFinished ? list.span.end.addingTimeInterval(-1) : list.span.now, calendar: list.span.calendar)
    }

    /// Where a minute is. Nil when the ground doesn't reach it.
    func x(of date: Date) -> CGFloat? {
        guard let part = parts.last(where: { $0.start <= date }), date <= part.end else { return nil }
        let seconds = part.end.timeIntervalSince(part.start)
        return seconds > 0 ? part.from + part.width * date.timeIntervalSince(part.start) / seconds : part.from
    }

    /// The minute at a place on the ground. The nearest one that is known, past the edges.
    func date(at x: CGFloat) -> Date? {
        guard let part = parts.first(where: { x < $0.to }) ?? parts.last else { return nil }
        let share = part.width > 0 ? min(1, max(0, (x - part.from) / part.width)) : 1
        return part.start.addingTimeInterval(part.end.timeIntervalSince(part.start) * share)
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
        var isMissing = false
        /// Which legs of a whole day it stands for.
        var legs = 0..<0
    }

    /// The least a visit on a whole day gets, which is as much as a finger can find.
    static let visit: CGFloat = 8
    /// The least for missing time, wide enough to be seen as a hole.
    static let missing: CGFloat = 16

    /// How wide three whole marks of a line are, with the space between them: dots for walking, short and long dashes
    /// for running and cycling. A line without marks gets as much as the dots.
    static func marks(_ way: DayLine.Way) -> CGFloat {
        switch way {
        case .still: 0
        case .walking, .driving, .unknown: 24
        case .running: 34
        case .cycling: 49
        }
    }

    /// Whatever is too narrow gets its least, and all stops make room for that in proportion to their length.
    static func shared(_ even: [CGFloat], least: [CGFloat], isStop: [Bool]) -> [CGFloat] {
        let room = even.reduce(0, +)
        var widths = even.indices.map { isStop[$0] ? least[$0] : max(even[$0], least[$0]) }
        var left = room - even.indices.filter { !isStop[$0] }.reduce(0) { $0 + widths[$1] }
        var free = even.indices.filter { isStop[$0] }
        while !free.isEmpty {
            let sum = free.reduce(0) { $0 + even[$1] }, part = sum > 0 ? max(0, left) / sum : 0
            let narrow = free.filter { even[$0] * part < least[$0] }
            if narrow.isEmpty {
                for index in free { widths[index] = even[index] * part }
                break
            }
            left -= narrow.reduce(0) { $0 + least[$1] }
            free.removeAll { narrow.contains($0) }
        }
        // The stops have nothing left to give, so whatever is wider than it has to be gives the rest.
        let over = widths.reduce(0, +) - room, spare = even.indices.reduce(0) { $0 + widths[$1] - least[$1] }
        if over > 0.01, spare > 0 {
            let part = min(1, over / spare)
            for index in even.indices { widths[index] -= (widths[index] - least[index]) * part }
        }
        let sum = widths.reduce(0, +)
        return sum > room + 0.01 && sum > 0 ? widths.map { $0 * room / sum } : widths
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
    /// `evenly` takes the two that are shortest together, so that a day full of errands doesn't end up in one of them.
    private static func joined(_ spans: [Span], evenly: Bool = false) -> [Span]? {
        func isPast(_ index: Int) -> Bool {
            guard spans.indices.contains(index), let leg = spans[index].leg else { return false }
            return leg.way != .still && !spans[index].isCurrent && !spans[index].isMissing
        }
        let pairs = spans.indices.compactMap { index -> (first: Int, last: Int, width: CGFloat)? in
            guard isPast(index) else { return nil }
            if isPast(index + 1) { return (index, index + 1, 0) }
            // Missing time between two journeys is never drawn as a way.
            return isPast(index + 2) && !spans[index + 1].isMissing ? (index, index + 2, spans[index + 1].width) : nil
        }
        func cost(_ pair: (first: Int, last: Int, width: CGFloat)) -> CGFloat { evenly ? spans[pair.first...pair.last].reduce(0) { $0 + $1.width } : pair.width }
        guard let pair = pairs.min(by: { cost($0) < cost($1) }), let a = spans[pair.first].leg, let b = spans[pair.last].leg else { return nil }
        let isLonger = a.end.timeIntervalSince(a.start) >= b.end.timeIntervalSince(b.start)
        let leg = DayLine.Leg(way: isLonger ? a.way : b.way, start: a.start, end: b.end, meters: [a.meters.first ?? 0, b.meters.last ?? 0], place: nil)
        var fewer = spans
        fewer.replaceSubrange(pair.first...pair.last, with: [Span(leg: leg, width: spans[pair.first...pair.last].reduce(0) { $0 + $1.width },
                                                                  legs: spans[pair.first].legs.lowerBound..<spans[pair.last].legs.upperBound)])
        return fewer
    }

    // MARK: Words

    /// Which hours have room, counted from Now backward, or from the right edge of a day that is over. `width` measures an hour as it is written.
    func hours(now: CGFloat, width: (Mark) -> CGFloat, onlyEnds: Bool = false) -> [Mark] {
        var edge = isFinished ? frame.width + 8 : frame.now - now / 2, shown: [Mark] = []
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
