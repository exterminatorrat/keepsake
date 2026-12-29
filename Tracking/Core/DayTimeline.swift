import CoreLocation
import Foundation

enum TravelMode: String, Codable, Sendable, CaseIterable {
    case walking, running, cycling, vehicle, flight, unknown
}

struct TrackCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    func distance(to other: TrackCoordinate) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

struct Stay: Equatable, Sendable {
    let center: TrackCoordinate
    /// Distance in metres that covers the saved points of this stop.
    let radius: Double
    var start: Date
    var end: Date
    /// Stops with the same number are the same place that day.
    var placeIndex: Int
    /// The last thing known today. The phone may still be there.
    var isOngoing: Bool
    /// Low when most of the stop is assumed from silence between two nearby points.
    let confidence: TrackingEvidence.Confidence
    /// Time with no saved point where leaving and coming back can't be ruled out.
    let assumedTime: TimeInterval

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

struct TripPause: Equatable, Sendable {
    let center: TrackCoordinate
    let start: Date
    let end: Date
}

struct Trip: Equatable, Sendable {
    let mode: TravelMode
    let confidence: TrackingEvidence.Confidence
    /// The next best explanation when the mode is not certain.
    let alternative: TravelMode?
    var start: Date
    var end: Date
    /// Metres along the saved points. Unrecorded stretches count as a straight line.
    let distance: Double
    let movingTime: TimeInterval
    let topSpeed: Double
    let pauses: [TripPause]
    let unrecordedTime: TimeInterval
    /// Separate lines. The space between two lines was not recorded.
    let lines: [[TrackCoordinate]]

    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Life360's published rule: at least half a mile and faster than 15 mph. It doesn't say who drove.
    var isDrive: Bool { mode == .vehicle && distance >= 804.672 && topSpeed > 6.7056 }
}

struct Gap: Equatable, Sendable {
    enum Reason: String, Codable, Sendable {
        case notRecording, interrupted, noLocation
    }

    var start: Date
    var end: Date
    let from: TrackCoordinate
    let to: TrackCoordinate
    let distance: Double
    let reason: Reason

    var duration: TimeInterval { end.timeIntervalSince(start) }
}

enum DayItem: Equatable, Sendable {
    case stay(Stay)
    case trip(Trip)
    case gap(Gap)

    var start: Date {
        switch self {
        case .stay(let value): value.start
        case .trip(let value): value.start
        case .gap(let value): value.start
        }
    }

    var end: Date {
        switch self {
        case .stay(let value): value.end
        case .trip(let value): value.end
        case .gap(let value): value.end
        }
    }
}

struct DayTotals: Equatable, Sendable {
    struct Travel: Equatable, Sendable {
        var distance = 0.0
        var time: TimeInterval = 0
        var trips = 0
    }

    private(set) var travel: [TravelMode: Travel] = [:]
    private(set) var timeInPlaces: TimeInterval = 0
    private(set) var places = 0
    private(set) var unrecordedTime: TimeInterval = 0
    private(set) var gaps = 0
    private(set) var drives = 0

    var distance: Double { travel.values.reduce(0) { $0 + $1.distance } }

    init(_ items: [DayItem]) {
        var seen = Set<Int>()
        for item in items {
            switch item {
            case .stay(let stay):
                timeInPlaces += stay.duration
                seen.insert(stay.placeIndex)
            case .trip(let trip):
                travel[trip.mode, default: Travel()].distance += trip.distance
                travel[trip.mode, default: Travel()].time += trip.duration
                travel[trip.mode, default: Travel()].trips += 1
                unrecordedTime += trip.unrecordedTime
                if trip.isDrive { drives += 1 }
            case .gap(let gap):
                unrecordedTime += gap.duration
                gaps += 1
            }
        }
        places = seen.count
    }
}

/// Turns saved points into stops, trips and gaps. It reads stored evidence only and never adds a point.
struct DayTimeline: Equatable, Sendable {
    let items: [DayItem]
    let totals: DayTotals

    /// `samples` may include the last point before and the first point after the interval, so a stop
    /// that spans midnight is seen whole. Items are then cut to the interval.
    init(samples: [CaptureSampleEnvelope], in interval: DateInterval, isOpen: Bool) {
        let points = Self.withoutJumps(Self.withRoughPath(samples.compactMap(Point.init).sorted { $0.time < $1.time }))
        var items = Self.build(points)
        if isOpen, case .stay(var last)? = items.last {
            last.isOngoing = true
            items[items.count - 1] = .stay(last)
        }
        self.items = Self.numberPlaces(items.compactMap { Self.clip($0, to: interval) })
        totals = DayTotals(self.items)
    }
}

// MARK: - Building

private struct Point {
    let time: Date
    let place: TrackCoordinate
    let accuracy: Double
    let speed: Double?
    let hint: Movement?
    let hintIsStrong: Bool
    let isStill: Bool
    let resumed: Bool
    let recordingID: UUID

    init?(_ item: CaptureSampleEnvelope) {
        let sample = item.sample
        let evidence = sample.tracking
        guard sample.isValid, evidence?.quality != .approximate, sample.horizontalAccuracy <= 500 else { return nil }
        time = sample.observedAt
        place = TrackCoordinate(latitude: sample.latitude, longitude: sample.longitude)
        accuracy = sample.horizontalAccuracy
        speed = (sample.speedAccuracy ?? .infinity) <= 3 ? sample.speed : nil
        let assisted = evidence?.motionAssisted == true && evidence?.movement != .unknown
        hint = assisted ? evidence?.movement : nil
        hintIsStrong = evidence?.confidence == .high
        isStill = sample.isStationary || evidence?.movement == .stationary
        resumed = evidence?.breakBefore == .resumed || evidence?.breakBefore == .start
        recordingID = item.epoch.recordingID
    }
}

private extension Point {
    init(_ point: Point, stillAt time: Date) {
        self.time = time
        place = point.place
        accuracy = point.accuracy
        speed = 0
        hint = point.hint
        hintIsStrong = point.hintIsStrong
        isStill = true
        resumed = false
        recordingID = point.recordingID
    }
}

private struct Step {
    let from: Point
    let to: Point
    let seconds: TimeInterval
    let distance: Double
    let speed: Double
    let recorded: Bool

    init(_ from: Point, _ to: Point) {
        self.from = from
        self.to = to
        seconds = to.time.timeIntervalSince(from.time)
        let moved = from.place.distance(to: to.place)
        recorded = seconds <= DayTimeline.silence
        let rate = seconds > 0 ? moved / seconds : 0
        // Position noise fakes speed over short steps, so the measured speed leads when there is one.
        if recorded, let measured = to.speed { speed = seconds > 20 ? max(rate, min(measured, rate * 2)) : measured }
        else { speed = moved > from.accuracy + to.accuracy ? rate : min(rate, 0.3) }
        // Error in each point makes a walk look longer than it was. Measured speed doesn't have that error.
        if recorded, let a = from.speed, let b = to.speed {
            distance = min(max((a + b) / 2 * seconds, moved * 0.6), moved * 1.1)
        } else {
            distance = moved
        }
    }
}

private struct Leg {
    var mode: TravelMode
    var steps: [Step]

    var seconds: TimeInterval { steps.reduce(0) { $0 + $1.seconds } }
    var distance: Double { steps.reduce(0) { $0 + $1.distance } }

    func share(_ test: (Step) -> Bool) -> Double {
        let total = seconds
        return total > 0 ? steps.reduce(0) { $0 + (test($1) ? $1.seconds : 0) } / total : 0
    }

    /// Share of the time with motion-chip evidence, and how much of that agrees with `mode`.
    func motion(_ mode: TravelMode) -> (known: Double, agrees: Double) {
        let known = share { $0.to.hint != nil && $0.to.hint != .stationary }
        guard known > 0 else { return (0, 0) }
        return (known, share { $0.to.hint.flatMap(TravelMode.init) == mode } / known)
    }

    /// Speed that the fastest part of the moving time reaches or passes.
    func speed(atShare share: Double) -> Double {
        let moving = steps.filter { $0.speed >= 0.5 }.sorted { $0.speed < $1.speed }
        let target = moving.reduce(0) { $0 + $1.seconds } * share
        var passed = 0.0
        for step in moving {
            passed += step.seconds
            if passed >= target { return step.speed }
        }
        return 0
    }

    /// People hold a pace. Traffic stops, creeps and surges.
    var hasWalkingRhythm: Bool {
        share { (0.6...2.3).contains($0.speed) } >= 0.6 && share { $0.speed > 3 } <= 0.05
    }

    /// Between tall buildings single steps are noise, but a minute of walking still covers a walker's distance.
    var hasWalkingAverage: Bool {
        let blurry = share { $0.to.accuracy > 15 || $0.to.speed == nil }
        guard blurry >= 0.5, let first = steps.first else { return false }
        var from = first.from, minutes = 0, walking = 0
        for step in steps where step.to.time.timeIntervalSince(from.time) >= 60 {
            let pace = from.place.distance(to: step.to.place) / step.to.time.timeIntervalSince(from.time)
            minutes += 1
            if (0.6...2.4).contains(pace) { walking += 1 }
            from = step.to
        }
        return minutes >= 2 && walking * 10 >= minutes * 7
    }
}

private extension TravelMode {
    static let candidates: [TravelMode] = [.walking, .running, .cycling, .vehicle]

    init?(_ movement: Movement) {
        switch movement {
        case .walking: self = .walking
        case .running: self = .running
        case .cycling: self = .cycling
        case .automotive: self = .vehicle
        case .stationary, .unknown: return nil
        }
    }

    /// How badly a speed in metres per second fits this mode. Zero is a perfect fit.
    func cost(_ speed: Double) -> Double {
        let table: [(limit: Double, cost: Double)] = switch self {
        case .walking: [(0.3, 1), (2.2, 0), (3, 1.5), (4.5, 4)]
        case .running: [(0.3, 3), (2, 3), (4.2, 0.1), (5, 0.6), (6.5, 2)]
        case .cycling: [(0.3, 1.5), (2.5, 2.2), (4, 0.9), (9, 0.1), (13, 1.5), (17, 4)]
        case .vehicle: [(0.3, 0.9), (2.2, 1.6), (5, 1.2), (9, 0.8), (13, 0.2), (.infinity, 0)]
        case .flight, .unknown: []
        }
        return table.first { speed < $0.limit }?.cost ?? 8
    }

    func changeCost(to other: TravelMode) -> Double {
        if self == other { return 0 }
        let wheels = (self == .cycling || self == .vehicle) && (other == .cycling || other == .vehicle)
        return wheels ? 14 : 10
    }
}

extension DayTimeline {
    /// Longer than this between two points means the time in between was not recorded.
    fileprivate static let silence: TimeInterval = 120
    private static let minimumStay: TimeInterval = 300
    private static let placeRadius = 80.0
    private static let bridge: TimeInterval = 900

    private static func build(_ saved: [Point]) -> [DayItem] {
        guard saved.count > 1 else { return [] }
        let points = withDepartures(saved)
        var items: [DayItem] = []
        var cursor = 0
        for range in stays(in: points) {
            items += travel(Array(points[cursor...range.lowerBound]))
            items.append(.stay(stay(points[range])))
            cursor = range.upperBound
        }
        items += travel(Array(points[cursor...]))
        return joinPauses(items)
    }

    /// Underground a phone may only know its place to a few hundred metres. Such points count only where good points
    /// on both sides show that the phone really travelled, so they can fill in a trip but never invent one.
    private static func withRoughPath(_ points: [Point]) -> [Point] {
        var result: [Point] = []
        var rough: [Point] = []
        for point in points {
            guard point.accuracy <= 200 else {
                rough.append(point)
                continue
            }
            if let last = result.last, last.recordingID == point.recordingID,
               point.time.timeIntervalSince(last.time) > silence, last.place.distance(to: point.place) > 1000 {
                for item in rough where item.recordingID == last.recordingID {
                    func isClear(of other: Point) -> Bool {
                        item.place.distance(to: other.place) > item.accuracy + other.accuracy
                    }
                    if isClear(of: result[result.count - 1]), isClear(of: point) { result.append(item) }
                }
            }
            rough = []
            result.append(point)
        }
        return result
    }

    /// Indoors the place can jump a few hundred metres and be back a minute later. A person can't do that, and someone
    /// who really goes there has a measured speed or a motion hint. The points stay saved, the summary leaves them out.
    private static func withoutJumps(_ points: [Point]) -> [Point] {
        func isSudden(_ a: Point, _ b: Point) -> Bool {
            let seconds = b.time.timeIntervalSince(a.time)
            return seconds > silence || a.place.distance(to: b.place) > 2.5 * seconds
        }
        var result: [Point] = []
        var index = 0
        while index < points.count {
            let point = points[index]
            guard let home = result.last, home.place.distance(to: point.place) > placeRadius, isSudden(home, point) else {
                result.append(point)
                index += 1
                continue
            }
            var next = index
            while next < points.count, points[next].recordingID == home.recordingID,
                  points[next].time.timeIntervalSince(point.time) <= minimumStay,
                  (placeRadius...500).contains(home.place.distance(to: points[next].place)),
                  (points[next].speed ?? 0) < 0.8, points[next].hint == nil || points[next].hint == .stationary { next += 1 }
            if next > index, next < points.count, points[next].recordingID == home.recordingID,
               home.place.distance(to: points[next].place) <= placeRadius, isSudden(points[next - 1], points[next]),
               // The phone may fall asleep on a jump. Then the next point can be hours later, back at home.
               point.time.timeIntervalSince(home.time) <= silence
                   || points[next].time.timeIntervalSince(points[next - 1].time) <= bridge {
                index = next
            } else {
                result.append(point)
                index += 1
            }
        }
        return result
    }

    // MARK: Stops

    /// Core Location goes quiet while the phone lies still and speaks again once it has moved. The quiet time
    /// belongs to the stop, so work back from the first point outside to when the phone must have left.
    private static func withDepartures(_ points: [Point]) -> [Point] {
        var result: [Point] = []
        for (a, b) in zip(points, points.dropFirst()) {
            result.append(a)
            let away = a.place.distance(to: b.place)
            guard b.time.timeIntervalSince(a.time) > silence, a.isStill, !b.resumed, a.recordingID == b.recordingID,
                  away <= 300 else { continue }
            let left = b.time.addingTimeInterval(-away / max(1.2, b.speed ?? 0))
            if left > a.time { result.append(Point(a, stillAt: left)) }
        }
        return result + [points[points.count - 1]]
    }

    private static func stays(in points: [Point]) -> [ClosedRange<Int>] {
        var found: [ClosedRange<Int>] = []
        var first = 0
        while first < points.count - 1 {
            var last = first
            var latitude = points[first].place.latitude
            var longitude = points[first].place.longitude
            while last + 1 < points.count, points[last + 1].recordingID == points[first].recordingID {
                let next = points[last + 1]
                let center = TrackCoordinate(latitude: latitude, longitude: longitude)
                guard center.distance(to: next.place) <= max(placeRadius, min(150, next.accuracy * 1.5)) else { break }
                last += 1
                let weight = 1 / Double(last - first + 1)
                latitude += (next.place.latitude - latitude) * weight
                longitude += (next.place.longitude - longitude) * weight
            }
            if points[last].time.timeIntervalSince(points[first].time) >= minimumStay,
               let settled = settled(points, in: first...last), !isTraffic(points[settled]) {
                if let before = found.last, wandered(points, from: before, to: settled) {
                    found[found.count - 1] = before.lowerBound...settled.upperBound
                } else {
                    found.append(settled)
                }
                first = max(settled.upperBound, first + 1)
            } else {
                first += 1
            }
        }
        return found
    }

    /// The part of a cluster where the phone had really arrived, without the last steps in and the first steps out.
    private static func settled(_ points: [Point], in range: ClosedRange<Int>) -> ClosedRange<Int>? {
        let center = middle(points[range])
        func arrived(_ index: Int) -> Bool {
            let point = points[index]
            return center.distance(to: point.place) <= max(40, point.accuracy * 1.5) && (point.speed ?? 0) < 0.7
        }
        guard let start = range.first(where: arrived), let end = range.last(where: arrived), start < end,
              points[end].time.timeIntervalSince(points[start].time) >= minimumStay else { return nil }
        return start...end
    }

    /// A short step away and back, usually indoor drift, doesn't end a stop.
    private static func wandered(_ points: [Point], from a: ClosedRange<Int>, to b: ClosedRange<Int>) -> Bool {
        let away = points[b.lowerBound].time.timeIntervalSince(points[a.upperBound].time)
        guard points[a.upperBound].recordingID == points[b.lowerBound].recordingID, away <= 900 else { return false }
        let center = middle(points[a])
        guard center.distance(to: middle(points[b])) <= 100 else { return false }
        let between = points[a.upperBound...b.lowerBound]
        if away <= minimumStay, between.allSatisfy({ center.distance(to: $0.place) <= 200 }) { return true }
        // Indoors the place can jump a few hundred metres and back. Someone who really goes there has a measured speed.
        return (between.count > 3 || away <= minimumStay) && between.allSatisfy { center.distance(to: $0.place) <= 500 }
            && between.filter { ($0.speed ?? 0) >= 0.8 }.count * 10 <= between.count
    }

    /// Sitting in a car in traffic isn't a stop when the motion chip keeps saying vehicle.
    private static func isTraffic(_ points: ArraySlice<Point>) -> Bool {
        guard let first = points.first, let last = points.last,
              last.time.timeIntervalSince(first.time) < 900 else { return false }
        let hinted = points.filter { $0.hint != nil }
        return hinted.count * 2 >= points.count
            && hinted.filter { $0.hint == .automotive }.count * 10 >= hinted.count * 7
    }

    /// Where most of the time was spent. Points are dense while moving and rare while still, so counting them would mislead.
    private static func middle(_ points: ArraySlice<Point>) -> TrackCoordinate {
        var weights = zip(points, points.dropFirst()).map { $1.time.timeIntervalSince($0.time) }
        weights.append(1)
        func median(_ values: [Double]) -> Double {
            let sorted = zip(values, weights).sorted { $0.0 < $1.0 }
            var remaining = weights.reduce(0, +) / 2
            for (value, weight) in sorted {
                remaining -= weight
                if remaining <= 0 { return value }
            }
            return sorted.last!.0
        }
        return TrackCoordinate(
            latitude: median(points.map(\.place.latitude)), longitude: median(points.map(\.place.longitude))
        )
    }

    private static func stay(_ points: ArraySlice<Point>) -> Stay {
        let center = middle(points)
        var assumed: TimeInterval = 0
        for (a, b) in zip(points, points.dropFirst()) {
            let seconds = b.time.timeIntervalSince(a.time)
            // Silence is normal while iOS sees the phone lying still. It proves nothing if the app was closed.
            if seconds > 600, b.resumed || !a.isStill { assumed += seconds }
        }
        let start = points.first!.time, end = points.last!.time
        let share = assumed / max(1, end.timeIntervalSince(start))
        return Stay(
            center: center, radius: points.map { center.distance(to: $0.place) }.max() ?? 0,
            start: start, end: end, placeIndex: 0, isOngoing: false,
            confidence: share < 0.1 ? .high : share < 0.5 ? .medium : .low, assumedTime: assumed
        )
    }

    // MARK: Travel

    private static func travel(_ points: [Point]) -> [DayItem] {
        var items: [DayItem] = []
        var run: [Step] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let step = Step(a, b)
            let sameRecording = a.recordingID == b.recordingID
            if sameRecording && step.seconds <= bridge {
                run.append(step)
                continue
            }
            items += trips(run)
            run = []
            items.append(.gap(Gap(
                start: a.time, end: b.time, from: a.place, to: b.place, distance: step.distance,
                reason: !sameRecording ? .notRecording : b.resumed ? .interrupted : .noLocation
            )))
        }
        return items + trips(run)
    }

    private static func trips(_ steps: [Step]) -> [DayItem] {
        guard let first = steps.first, let last = steps.last else { return [] }
        let reach = steps.map { first.from.place.distance(to: $0.to.place) }.max() ?? 0
        // Too small to be a trip: a few steps around a stop, or position noise.
        guard reach >= 100 else { return [] }
        let hidden = steps.filter { !$0.recorded }.reduce(0) { $0 + $1.seconds }
        if hidden > 0.8 * last.to.time.timeIntervalSince(first.from.time), hidden > silence * 2, steps.count < 4 {
            return [.gap(Gap(
                start: first.from.time, end: last.to.time, from: first.from.place, to: last.to.place,
                distance: first.from.place.distance(to: last.to.place),
                reason: steps.contains { $0.to.resumed } ? .interrupted : .noLocation
            ))]
        }
        return tidy(classify(steps)).map { .trip(trip($0)) }
    }

    /// Steps in at least three minutes of an even walking pace. The motion chip can call a walk a car ride for minutes,
    /// but traffic never keeps such a pace: it stops, creeps and surges.
    private static func steadyWalks(_ steps: [Step]) -> [Bool] {
        var result = [Bool](repeating: false, count: steps.count)
        var first = 0, seconds = 0.0, walking = 0.0
        func pace(_ step: Step) -> Double { step.recorded && (0.6...2.3).contains(step.speed) ? step.seconds : 0 }
        for last in steps.indices {
            if steps[last].speed > 3 || !steps[last].recorded {
                (first, seconds, walking) = (last + 1, 0, 0)
                continue
            }
            seconds += steps[last].seconds
            walking += pace(steps[last])
            while seconds - steps[first].seconds >= 180 {
                seconds -= steps[first].seconds
                walking -= pace(steps[first])
                first += 1
            }
            if seconds >= 180, walking >= 0.85 * seconds { for index in first...last { result[index] = true } }
        }
        return result
    }

    /// The cheapest explanation of the whole run: each step pays for a poor fit, each change of mode pays a fee.
    private static func classify(_ steps: [Step]) -> [Leg] {
        let modes = TravelMode.candidates
        let paces = steadyWalks(steps)
        var totals = [Double](repeating: 0, count: modes.count)
        var choices: [[Int]] = []
        for (position, step) in steps.enumerated() {
            let weight = step.recorded ? min(step.seconds, 20) / 10 : 3
            var next = totals
            var choice = [Int](repeating: 0, count: modes.count)
            for (index, mode) in modes.enumerated() {
                let best = modes.indices.min {
                    totals[$0] + modes[$0].changeCost(to: mode) < totals[$1] + modes[$1].changeCost(to: mode)
                }!
                choice[index] = best
                var cost = mode.cost(step.speed)
                if step.recorded, let hint = step.to.hint.flatMap(TravelMode.init), hint != mode,
                   !(paces[position] && hint == .vehicle) {
                    cost += step.to.hintIsStrong ? 3 : 1.5
                }
                next[index] = totals[best] + modes[best].changeCost(to: mode) + cost * weight
            }
            totals = next
            choices.append(choice)
        }
        var state = modes.indices.min { totals[$0] < totals[$1] }!
        var labels = [Int](repeating: 0, count: steps.count)
        for index in steps.indices.reversed() {
            labels[index] = state
            state = choices[index][state]
        }
        var legs: [Leg] = []
        for (step, label) in zip(steps, labels) {
            if legs.last?.mode == modes[label] { legs[legs.count - 1].steps.append(step) }
            else { legs.append(Leg(mode: modes[label], steps: [step])) }
        }
        return legs
    }

    /// Speed alone can't tell a crawl through traffic from a walk, or a slow street from a bike. What is around it can.
    private static func tidy(_ input: [Leg]) -> [Leg] {
        var legs = input
        for index in legs.indices where legs[index].mode != .vehicle {
            let after = index > 0 && input[index - 1].mode == .vehicle
            let before = index + 1 < input.count && input[index + 1].mode == .vehicle
            let leg = legs[index]
            let motion = leg.motion(leg.mode)
            guard after || before, motion.known < 0.3 || motion.agrees < 0.5 else { continue }
            let walks = leg.hasWalkingRhythm || (!(after && before) && leg.hasWalkingAverage)
            if leg.mode == .walking ? !walks : leg.seconds < 600 { legs[index].mode = .vehicle }
        }
        return merge(legs)
    }

    private static func merge(_ legs: [Leg]) -> [Leg] {
        var merged: [Leg] = []
        for leg in legs {
            if merged.last?.mode == leg.mode { merged[merged.count - 1].steps += leg.steps }
            else { merged.append(leg) }
        }
        // A few seconds of another mode is noise, not a trip.
        while merged.count > 1, let index = merged.indices.first(where: {
            merged[$0].seconds < 60 || merged[$0].distance < 60
        }) {
            let small = merged.remove(at: index)
            if index == 0 { merged[0].steps = small.steps + merged[0].steps }
            else { merged[index - 1].steps += small.steps }
            if index > 0, index < merged.count, merged[index - 1].mode == merged[index].mode {
                merged[index - 1].steps += merged.remove(at: index).steps
            }
        }
        return merged
    }

    private static func trip(_ leg: Leg, pauses: [TripPause] = []) -> Trip {
        var mode = leg.mode
        let motion = leg.motion(mode)
        let supported = motion.known >= 0.5 && motion.agrees >= 0.7
        let contradicted = motion.known >= 0.3 && motion.agrees < 0.4
        let fast = leg.speed(atShare: 0.85)
        let usual = leg.speed(atShare: 0.5)
        var confidence = TrackingEvidence.Confidence.low
        var alternative: TravelMode?
        switch mode {
        case .vehicle:
            if fast > 110 { mode = .flight }
            confidence = fast >= 14 || (supported && fast >= 7) ? .high : fast >= 9 || supported ? .medium : .low
            if confidence != .high { alternative = fast < 3 ? .walking : .cycling }
        case .walking:
            confidence = supported ? .high : leg.hasWalkingRhythm && leg.seconds >= 180 ? .medium : .low
            if confidence != .high { alternative = usual > 2 ? .running : .vehicle }
        case .running:
            confidence = supported ? .high : (2.3...4.5).contains(usual) ? .medium : .low
            if confidence != .high { alternative = usual > 3.5 ? .cycling : .walking }
        case .cycling:
            confidence = supported ? .high : .low
            if confidence != .high { alternative = .vehicle }
        case .flight, .unknown:
            break
        }
        if contradicted, fast < 14 { confidence = .low }
        let hidden = leg.steps.filter { !$0.recorded }.reduce(0) { $0 + $1.seconds }
        if hidden > 0.5 * leg.seconds, confidence == .high { confidence = .medium }
        return Trip(
            mode: mode, confidence: confidence, alternative: alternative,
            start: leg.steps.first!.from.time, end: leg.steps.last!.to.time,
            distance: leg.distance,
            movingTime: leg.steps.filter { $0.speed >= 0.5 }.reduce(0) { $0 + $1.seconds },
            topSpeed: leg.speed(atShare: 0.98), pauses: pauses, unrecordedTime: hidden, lines: lines(leg.steps)
        )
    }

    private static func lines(_ steps: [Step]) -> [[TrackCoordinate]] {
        var lines = [[steps[0].from.place]]
        for step in steps {
            if step.recorded { lines[lines.count - 1].append(step.to.place) }
            else { lines.append([step.to.place]) }
        }
        return lines.filter { $0.count > 1 }
    }

    /// Fuel, a school gate or a long queue: under ten minutes between two vehicle trips stays one trip.
    private static func joinPauses(_ items: [DayItem]) -> [DayItem] {
        var result: [DayItem] = []
        for item in items {
            guard case .trip(let next) = item, next.mode == .vehicle, result.count >= 2,
                  case .stay(let pause) = result[result.count - 1], pause.duration < 600,
                  case .trip(let last) = result[result.count - 2], last.mode == .vehicle else {
                result.append(item)
                continue
            }
            result.removeLast(2)
            let surer = last.confidence.rank >= next.confidence.rank ? last : next
            result.append(.trip(Trip(
                mode: .vehicle, confidence: surer.confidence, alternative: surer.alternative,
                start: last.start, end: next.end, distance: last.distance + next.distance,
                movingTime: last.movingTime + next.movingTime, topSpeed: max(last.topSpeed, next.topSpeed),
                pauses: last.pauses + [TripPause(center: pause.center, start: pause.start, end: pause.end)] + next.pauses,
                unrecordedTime: last.unrecordedTime + next.unrecordedTime, lines: last.lines + next.lines
            )))
        }
        return result
    }

    // MARK: Day

    /// Something that crosses midnight shows on both days. The caller loads only one point beyond each edge,
    /// so a trip's distance is already that day's part.
    private static func clip(_ item: DayItem, to interval: DateInterval) -> DayItem? {
        guard item.end > interval.start, item.start < interval.end else { return nil }
        switch item {
        case .stay(var stay):
            stay.start = max(stay.start, interval.start)
            stay.end = min(stay.end, interval.end)
            return .stay(stay)
        case .gap(var gap):
            gap.start = max(gap.start, interval.start)
            gap.end = min(gap.end, interval.end)
            return .gap(gap)
        case .trip(var trip):
            trip.start = max(trip.start, interval.start)
            trip.end = min(trip.end, interval.end)
            return .trip(trip)
        }
    }

    private static func numberPlaces(_ items: [DayItem]) -> [DayItem] {
        var centers: [TrackCoordinate] = []
        return items.map { item in
            guard case .stay(var stay) = item else { return item }
            if let known = centers.firstIndex(where: { $0.distance(to: stay.center) <= 120 }) {
                stay.placeIndex = known
            } else {
                stay.placeIndex = centers.count
                centers.append(stay.center)
            }
            return .stay(stay)
        }
    }
}

private extension TrackingEvidence.Confidence {
    var rank: Int {
        switch self {
        case .low: 0
        case .medium: 1
        case .high: 2
        }
    }
}
