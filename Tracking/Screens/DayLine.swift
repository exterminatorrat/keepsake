import CoreGraphics
import Foundation

/// Someone's day as one line: how far they were from where the day began, and how they got there.
/// Made once from a day that was read. Only `drawing` knows about the screen and the time.
struct DayLine: Equatable, Sendable {
    /// How a piece of the line is drawn. `unknown` also stands for time without any news.
    enum Way: Hashable, Sendable, CaseIterable {
        case still, walking, running, cycling, driving, unknown

        init(_ movement: Movement) {
            self = switch movement {
            case .stationary: .still
            case .walking: .walking
            case .running: .running
            case .cycling: .cycling
            case .automotive: .driving
            case .unknown: .unknown
            }
        }
    }

    struct Leg: Equatable, Sendable {
        let way: Way
        let start: Date
        let end: Date
        /// Meters from the day's first place, evenly spread over the leg. Two, or three when it went farther out than both its ends.
        let meters: [Double]
        /// Where they stood. Nil on the way.
        let place: DayJournal.Point?
    }

    /// What is known about the time up to now.
    enum Ending: Equatable, Sendable {
        case now, lastSeen(Date), paused(Date)
    }

    let legs: [Leg]
    var farthest: Double { legs.flatMap(\.meters).max() ?? 0 }
    /// When they first went anywhere.
    var departure: Date? { legs.first { $0.way != .still }?.start }

    init(legs: [Leg]) { self.legs = legs }

    init(_ journal: DayJournal) {
        let entries = journal.entries
        func place(_ index: Int) -> DayJournal.Point? {
            guard entries.indices.contains(index), case .stop(let stop) = entries[index].kind else { return nil }
            return stop.point
        }
        let first = entries.lazy.compactMap { entry -> DayJournal.Point? in
            switch entry.kind {
            case .stop(let stop): stop.point
            case .journey(let journey): journey.lines.first?.first
            case .gap: nil
            }
        }.first
        guard let first else { legs = []; return }
        var level = 0.0
        legs = entries.enumerated().map { index, entry in
            let meters: [Double], way: Way
            switch entry.kind {
            case .stop(let stop):
                let here = stop.point.meters(to: first)
                (meters, way) = ([here, here], .still)
            case .journey(let journey):
                // A day's line needs the shape of a trip, not each of its points.
                let points = journey.lines.flatMap { $0 }
                let some = stride(from: 0, to: points.count, by: max(1, points.count / 24)).map { points[$0].meters(to: first) }
                let end = (place(index + 1) ?? points.last)?.meters(to: first) ?? level
                let start = index == 0 ? some.first ?? 0 : level
                let peak = some.max() ?? 0
                meters = peak > max(start, end) * 1.15 + 60 ? [start, peak, end] : [start, end]
                way = Way(journey.movement)
            case .gap:
                // Nobody knows the way, only where it led.
                meters = [level, place(index + 1)?.meters(to: first) ?? level]
                way = .unknown
            }
            level = meters.last ?? level
            return Leg(way: way, start: entry.start, end: entry.end, meters: meters, place: place(index))
        }
    }

    // MARK: On screen

    struct Drawing: Equatable, Sendable {
        struct Stroke: Equatable, Sendable {
            let way: Way
            /// One after the other, joined by soft curves.
            let points: [CGPoint]
            var isCurrent = false
        }

        struct Stop: Equatable, Sendable {
            let place: DayJournal.Point
            let start: Date
            let end: Date
            let from: CGPoint
            let width: CGFloat
        }

        var strokes: [Stroke] = []
        var stops: [Stop] = []
        /// Where the person stands, or stood when last heard from.
        var end: CGPoint?
        /// Nothing was heard after `end`.
        var isOpen = false
        /// They stopped sharing at `end`.
        var isPaused = false
    }

    /// Time runs evenly from left to right. Only the leg someone is on right now is never narrower than `currentMinimum`.
    /// Height is distance, and the farthest place of the day reaches the top.
    func drawing(in size: CGSize, from: Date, now: Date, ending: Ending = .now, currentMinimum: CGFloat = 0) -> Drawing {
        let limit = switch ending {
        case .now: now
        case .lastSeen(let date), .paused(let date): min(date, now)
        }
        let total = now.timeIntervalSince(from)
        var shown = legs.filter { $0.end > from && $0.start < limit }
        guard total > 0, size.width > 0, let last = shown.last else { return Drawing() }
        // They are still where they were, or still on the way.
        if ending != .lastSeen(limit) || last.end > limit {
            shown[shown.count - 1] = Leg(way: last.way, start: last.start, end: limit, meters: last.meters, place: last.place)
        }

        let current = ending == .now && last.way != .still ? max(from, last.start) : nil
        let usual = current.map { size.width * $0.timeIntervalSince(from) / total } ?? size.width
        let bend = current == nil ? size.width : min(usual, size.width - min(currentMinimum, size.width))
        func x(_ date: Date) -> CGFloat {
            let even = size.width * min(1, max(0, date.timeIntervalSince(from) / total))
            guard bend < usual else { return even }
            return even <= usual ? even * bend / usual : size.width - (size.width - even) * (size.width - bend) / (size.width - usual)
        }
        // A day spent around one corner stays nearly flat.
        let scale = max(farthest, 400)
        func y(_ meters: Double) -> CGFloat { size.height * (1 - min(1, meters / scale)) }

        var drawing = Drawing()
        for (index, leg) in shown.enumerated() {
            let a = x(leg.start), b = x(leg.end)
            let points = leg.meters.enumerated().map { step, meters in
                CGPoint(x: a + (b - a) * CGFloat(step) / CGFloat(max(1, leg.meters.count - 1)), y: y(meters))
            }
            drawing.strokes.append(.init(way: leg.way, points: points, isCurrent: index == shown.count - 1 && ending == .now))
            if let place = leg.place {
                drawing.stops.append(.init(place: place, start: leg.start, end: leg.end, from: points[0], width: b - a))
            }
            drawing.end = points.last
        }
        if case .paused = ending { drawing.isPaused = true }
        if case .lastSeen = ending, let end = drawing.end {
            drawing.isOpen = true
            drawing.strokes.append(.init(way: .unknown, points: [end, CGPoint(x: size.width, y: end.y)]))
        }
        return drawing
    }
}

/// The hours over several day lines that share one scale.
struct DayHours: Equatable, Sendable {
    struct Mark: Equatable, Sendable, Identifiable {
        let date: Date
        let x: CGFloat
        var id: Date { date }
    }

    let start: Date
    let marks: [Mark]

    /// Begins on the hour before anyone first went out, and shows at least three hours.
    /// The last hour leaves `room` for the word Now.
    init(_ lines: [DayLine], now: Date, width: CGFloat, room: CGFloat = 49, calendar: Calendar) {
        let midnight = calendar.startOfDay(for: now)
        let first = lines.compactMap(\.departure).min() ?? now
        let early = max(midnight, min(first, now.addingTimeInterval(-3 * 3600)))
        let start = calendar.dateInterval(of: .hour, for: early)?.start ?? early
        self.start = start
        let total = max(1, now.timeIntervalSince(start)), hours = total / 3600
        let step = [1.0, 2, 3, 4, 6].first { hours / $0 <= 4.2 } ?? 6
        marks = stride(from: 0, to: hours, by: step).compactMap { hour in
            let x = width * hour * 3600 / total
            return x < width - room ? Mark(date: start.addingTimeInterval(hour * 3600), x: x) : nil
        }
    }
}
