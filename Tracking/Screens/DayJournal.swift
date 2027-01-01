import Foundation

/// One local day of saved observations, arranged as stops, journeys and missing time.
///
/// Built only from what was stored. It never fills a gap, and a route line never
/// crosses a recording, a break marker or a silence.
struct DayJournal: Equatable, Sendable {
    struct Point: Hashable, Sendable {
        let latitude: Double
        let longitude: Double
    }

    struct Stop: Equatable, Sendable {
        /// Matches the numbered marker on the map.
        let number: Int
        let point: Point
        /// The last stop has no known end. Its silence is not evidence of leaving.
        let isLast: Bool
    }

    struct Journey: Hashable, Sendable {
        let movement: Movement
        let meters: Double
        /// Separate lines. The space between two of them was not observed.
        let lines: [[Point]]
    }

    enum GapReason: Hashable, Sendable {
        case signalLost, interrupted, notRecording, noUpdates
    }

    struct Entry: Equatable, Identifiable, Sendable {
        enum Kind: Equatable, Sendable {
            case stop(Stop)
            case journey(Journey)
            case gap(GapReason)
        }

        let id: Int
        let start: Date
        let end: Date
        let kind: Kind

        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    /// Shorter pauses stay inside the journey, and shorter silences only open the line.
    static let minimumStop: TimeInterval = 5 * 60
    static let minimumGap: TimeInterval = 5 * 60
    static let maximumLineInterval: TimeInterval = 60
    static let stopRadius: Double = 120

    let entries: [Entry]
    let lastSample: RouteSample?

    static let empty = DayJournal([])

    var meters: Double {
        entries.reduce(0) { total, entry in
            if case .journey(let journey) = entry.kind { return total + journey.meters }
            return total
        }
    }

    var stops: [Stop] {
        entries.compactMap { entry -> Stop? in
            guard case .stop(let stop) = entry.kind else { return nil }
            return stop
        }
    }

    var journeys: [Journey] {
        entries.compactMap { entry -> Journey? in
            guard case .journey(let journey) = entry.kind else { return nil }
            return journey
        }
    }

    /// A day that was read before, with its entries put in order.
    init(entries: [Entry], lastSample: RouteSample?) {
        self.entries = entries
        self.lastSample = lastSample
    }

    init(_ items: [CaptureSampleEnvelope]) {
        let items = items.filter(\.sample.isValid)
        lastSample = items.last?.sample
        var entries: [Entry] = []
        var stopNumber = 0

        func append(_ start: Date, _ end: Date, _ kind: Entry.Kind) {
            // A few stray points between two silences are not worth splitting the missing time.
            if case .gap(let reason) = kind, let last = entries.last, case .gap(let earlier) = last.kind {
                entries[entries.count - 1] = Entry(
                    id: last.id, start: last.start, end: end, kind: .gap(reason == earlier ? reason : .noUpdates)
                )
                return
            }
            entries.append(Entry(id: entries.count, start: start, end: end, kind: kind))
        }

        let blocks = Self.blocks(items)
        for (index, block) in blocks.enumerated() {
            if let reason = block.gapBefore, block.range.lowerBound > 0 {
                append(items[block.range.lowerBound - 1].sample.observedAt,
                       items[block.range.lowerBound].sample.observedAt, .gap(reason))
            }
            let runs = Self.runs(items, in: block.range)
            for (position, run) in runs.enumerated() {
                let start = items[run.range.lowerBound].sample.observedAt
                let isLast = index == blocks.count - 1 && position == runs.count - 1
                // A run ends where the next one starts, since nothing was missed between them.
                let end = position + 1 < runs.count
                    ? items[runs[position + 1].range.lowerBound].sample.observedAt
                    : items[run.range.upperBound - 1].sample.observedAt
                switch run.state {
                case .still:
                    guard isLast || end.timeIntervalSince(start) >= Self.minimumStop else { continue }
                    stopNumber += 1
                    append(start, end, .stop(Stop(
                        number: stopNumber, point: Self.center(items, in: run.range), isLast: isLast
                    )))
                case .moving(let movement):
                    let (lines, meters) = Self.lines(items, in: run.range)
                    guard !lines.isEmpty else { continue }
                    append(start, end, .journey(Journey(movement: movement, meters: meters, lines: lines)))
                }
            }
        }
        self.entries = entries
    }

    /// The tracker's own reading of a day, in the shape the screens draw.
    init(_ day: DayTimeline, lastSample: RouteSample? = nil) {
        self.lastSample = lastSample
        var stopNumber = 0
        entries = day.items.enumerated().map { index, item in
            let kind: Entry.Kind
            switch item {
            case .stay(let stay):
                stopNumber += 1
                kind = .stop(Stop(number: stopNumber, point: Point(stay.center), isLast: index == day.items.count - 1))
            case .trip(let trip):
                let lines = trip.lines.filter { $0.count > 1 }.map { $0.map { Point($0) } }
                // Without two good points there is no way to draw, only the knowledge that they moved.
                kind = lines.isEmpty ? .gap(.signalLost)
                    : .journey(Journey(movement: Movement(trip.mode), meters: trip.distance, lines: lines))
            case .gap(let gap):
                kind = switch gap.reason {
                case .notRecording: .gap(.notRecording)
                case .interrupted: .gap(.interrupted)
                case .noLocation: .gap(.signalLost)
                }
            }
            return Entry(id: index, start: item.start, end: item.end, kind: kind)
        }
    }

    // MARK: Splitting at silences

    private struct Block {
        var range: Range<Int>
        let gapBefore: GapReason?
    }

    private static func blocks(_ items: [CaptureSampleEnvelope]) -> [Block] {
        guard !items.isEmpty else { return [] }
        var blocks = [Block(range: 0..<1, gapBefore: nil)]
        for index in items.indices.dropFirst() {
            if let reason = gap(from: items[index - 1], to: items[index]) {
                blocks.append(Block(range: index..<(index + 1), gapBefore: reason))
            } else {
                blocks[blocks.count - 1].range = blocks[blocks.count - 1].range.lowerBound..<(index + 1)
            }
        }
        return blocks
    }

    private static func gap(from a: CaptureSampleEnvelope, to b: CaptureSampleEnvelope) -> GapReason? {
        guard b.sample.observedAt.timeIntervalSince(a.sample.observedAt) > minimumGap else { return nil }
        if a.epoch.recordingID != b.epoch.recordingID { return .notRecording }
        switch b.sample.tracking?.breakBefore {
        case .signalLoss: return .signalLost
        case .resumed: return .interrupted
        case .start: return .notRecording
        case .timeGap, .implausibleJump, nil: break
        }
        if a.epoch != b.epoch { return .interrupted }
        // Core Location goes quiet while the phone rests. Waking in the same place is a stay.
        let rested = a.sample.isStationary || a.sample.tracking?.movement == .stationary
        return rested && distance(a.sample, b.sample) <= reach(a.sample, b.sample) ? nil : .noUpdates
    }

    // MARK: Stops and journeys

    private enum State: Equatable {
        case still
        case moving(Movement)
    }

    private struct Run {
        var state: State
        var range: Range<Int>
    }

    private static func runs(_ items: [CaptureSampleEnvelope], in range: Range<Int>) -> [Run] {
        var runs: [Run] = []
        for index in range {
            let sample = items[index].sample
            let state: State
            switch observed(sample) {
            case .some(let seen):
                state = seen
            case .none:
                // An unlabelled point keeps the current state until it is clearly somewhere else.
                guard let run = runs.last else { state = .still; break }
                let anchor = items[run.range.lowerBound].sample
                state = run.state == .still && distance(anchor, sample) > reach(anchor, sample)
                    ? .moving(.unknown) : run.state
            }
            if runs.last?.state == state {
                runs[runs.count - 1].range = runs[runs.count - 1].range.lowerBound..<(index + 1)
            } else {
                runs.append(Run(state: state, range: index..<(index + 1)))
            }
        }

        func seconds(_ position: Int) -> TimeInterval {
            let next = position + 1 < runs.count ? runs[position + 1].range.lowerBound : runs[position].range.upperBound - 1
            return items[next].sample.observedAt.timeIntervalSince(items[runs[position].range.lowerBound].sample.observedAt)
        }

        func merge() {
            runs = runs.reduce(into: []) { merged, run in
                if let last = merged.last, last.state == run.state {
                    merged[merged.count - 1].range = last.range.lowerBound..<run.range.upperBound
                } else {
                    merged.append(run)
                }
            }
        }

        // Drift around one place is not a journey.
        for position in runs.indices where runs[position].state != .still {
            let before = position > 0 && runs[position - 1].state == .still
            let after = position + 1 < runs.count && runs[position + 1].state == .still
            guard before || after else { continue }
            let anchor = items[before ? runs[position].range.lowerBound - 1 : runs[position + 1].range.lowerBound].sample
            let stayed = runs[position].range.allSatisfy { distance(anchor, items[$0].sample) <= reach(anchor, items[$0].sample) }
            let returned = (before && after) || seconds(position) < 60
            if stayed && returned { runs[position].state = .still }
        }
        merge()

        // A red light is not a stop, and a brief change of label is not a new journey.
        for position in runs.indices.dropFirst() {
            guard position + 1 < runs.count, runs[position - 1].state != .still, runs[position + 1].state != .still else { continue }
            // Crawling traffic can look like a walk between two halves of the same drive.
            let inTraffic = runs[position - 1].state == .moving(.automotive) && runs[position + 1].state == .moving(.automotive)
            let limit: TimeInterval = runs[position].state == .still ? minimumStop : inTraffic ? 180 : 90
            if seconds(position) < limit { runs[position].state = runs[position - 1].state }
        }
        merge()
        return runs
    }

    private static func observed(_ sample: RouteSample) -> State? {
        if sample.tracking?.quality == .precise, let movement = sample.tracking?.movement, movement != .unknown {
            return movement == .stationary ? .still : .moving(movement)
        }
        return sample.isStationary ? .still : nil
    }

    // MARK: Geometry

    private static func center(_ items: [CaptureSampleEnvelope], in range: Range<Int>) -> Point {
        let best = items[range].min { $0.sample.horizontalAccuracy < $1.sample.horizontalAccuracy }!.sample
        return Point(latitude: best.latitude, longitude: best.longitude)
    }

    private static func lines(_ items: [CaptureSampleEnvelope], in range: Range<Int>) -> ([[Point]], Double) {
        var lines: [[Point]] = []
        var line: [Point] = []
        var meters = 0.0
        // Start from the stop just left, when nothing separates it from the first moving point.
        let first = range.lowerBound > 0 && connects(items[range.lowerBound - 1], items[range.lowerBound])
            ? range.lowerBound - 1 : range.lowerBound

        func close() {
            if line.count > 1 { lines.append(line) }
            line = []
        }

        for index in first..<range.upperBound {
            let sample = items[index].sample
            guard drawable(sample) else { close(); continue }
            if !line.isEmpty {
                if connects(items[index - 1], items[index]) {
                    meters += distance(items[index - 1].sample, sample)
                } else {
                    close()
                }
            }
            line.append(Point(latitude: sample.latitude, longitude: sample.longitude))
        }
        close()
        return (lines, meters)
    }

    private static func drawable(_ sample: RouteSample) -> Bool {
        switch sample.tracking?.quality {
        case .precise, .delayed: sample.horizontalAccuracy <= RouteHistory.maximumRouteAccuracy
        case .weak, .approximate: false
        case nil: sample.horizontalAccuracy <= 50
        }
    }

    private static func connects(_ a: CaptureSampleEnvelope, _ b: CaptureSampleEnvelope) -> Bool {
        a.epoch == b.epoch && b.sample.tracking?.breakBefore == nil
            && drawable(a.sample) && drawable(b.sample)
            && b.sample.observedAt.timeIntervalSince(a.sample.observedAt) <= maximumLineInterval
    }

    private static func reach(_ a: RouteSample, _ b: RouteSample) -> Double {
        max(stopRadius, a.horizontalAccuracy + b.horizontalAccuracy)
    }

    private static func distance(_ a: RouteSample, _ b: RouteSample) -> Double {
        let radians = Double.pi / 180
        let latitude = (b.latitude - a.latitude) * radians
        let longitude = (b.longitude - a.longitude) * radians
        let h = pow(sin(latitude / 2), 2)
            + cos(a.latitude * radians) * cos(b.latitude * radians) * pow(sin(longitude / 2), 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(h)))
    }
}

extension DayJournal.Point {
    init(_ place: TrackCoordinate) { self.init(latitude: place.latitude, longitude: place.longitude) }
}

extension Movement {
    init(_ mode: TravelMode) {
        self = switch mode {
        case .walking: .walking
        case .running: .running
        case .cycling: .cycling
        case .vehicle: .automotive
        case .flight, .unknown: .unknown
        }
    }
}
