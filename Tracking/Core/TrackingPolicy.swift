import CoreLocation
import Foundation

struct MotionHint: Sendable {
    let movement: Movement
    let confidence: TrackingEvidence.Confidence
    let since: Date
}

struct TrackingConditions: Sendable {
    let precise: Bool
    let background: Bool
    let lowPower: Bool
    let lowBattery: Bool
    let thermalPressure: Bool
    let motion: MotionHint?

    var conserve: Bool { lowPower || lowBattery || thermalPressure }
}

struct MovementInterval: Equatable, Sendable {
    let epoch: CaptureEpoch
    let movement: Movement
    let start: Date
    var end: Date
    var observations: Int
    let breakBefore: TrackingEvidence.Break?
}

struct MovementTimeline {
    private(set) var current: MovementInterval?

    mutating func consume(_ page: CapturePage) -> [MovementInterval] {
        var closed: [MovementInterval] = []
        for item in page.items {
            let sample = item.sample
            let evidence = sample.tracking
            let movement = evidence?.quality == .precise ? evidence?.movement ?? .unknown : .unknown
            let gap = current.map {
                sample.observedAt.timeIntervalSince($0.end) > 60
                    && !($0.movement == .stationary && movement == .stationary
                         && sample.observedAt.timeIntervalSince($0.end) <= (evidence?.conservingPower == true ? 300 : 120))
            } ?? false
            if current?.epoch != item.epoch || current?.movement != movement || gap || evidence?.breakBefore != nil {
                if let current { closed.append(current) }
                current = MovementInterval(
                    epoch: item.epoch, movement: movement, start: sample.observedAt, end: sample.observedAt,
                    observations: 1, breakBefore: evidence?.breakBefore ?? (gap ? .timeGap : nil)
                )
            } else {
                current?.end = sample.observedAt
                current?.observations += 1
            }
        }
        return closed
    }
}

struct TrackingReport: Sendable {
    let days: Int
    private(set) var saved = 0
    private(set) var sessions = 0
    private(set) var trips = 0
    private(set) var gaps = 0
    private(set) var longestGap = 0
    private var precise = 0
    private var background = 0
    private var conserving = 0
    private var resumes = 0
    private var signalLosses = 0
    private var jumps = 0
    private var timeBreaks = 0
    private var missing = 0
    private var modes: [Movement: Int] = [:]
    private var lastEpoch: CaptureEpoch?
    private var lastObservation: Date?
    private var lastMoving = false
    private var movingRun = 0

    init(days: Int) { self.days = days }

    static func load(from store: any LocalCaptureHistoryReading, days: Int, now: Date) async throws -> Self {
        let interval = CapturePageInterval(start: now.addingTimeInterval(-Double(days) * 86400), end: now)
        var result = Self(days: days)
        var cursor: CapturePageCursor?
        repeat {
            try Task.checkCancellation()
            let page = try await store.readPage(interval: interval, now: now, limit: 128, cursor: cursor)
            for item in page.items { result.add(item) }
            cursor = page.nextCursor
        } while cursor != nil
        try Task.checkCancellation()
        return result
    }

    mutating func add(_ item: CaptureSampleEnvelope) {
        saved += 1
        let sample = item.sample
        let evidence = sample.tracking
        let mode = evidence?.quality == .precise ? evidence?.movement ?? .unknown : .unknown
        let moving = mode != .unknown && mode != .stationary
        modes[mode, default: 0] += 1
        if evidence == nil { missing += 1 }
        if evidence?.quality == .precise { precise += 1 }
        if evidence?.background == true { background += 1 }
        if evidence?.conservingPower == true { conserving += 1 }
        switch evidence?.breakBefore {
        case .resumed: resumes += 1
        case .signalLoss: signalLosses += 1
        case .implausibleJump: jumps += 1
        case .timeGap: timeBreaks += 1
        case .start, nil: break
        }
        let sameSession = lastEpoch == item.epoch
        if !sameSession { sessions += 1 }
        let seconds = lastObservation.map { sample.observedAt.timeIntervalSince($0) } ?? 0
        if sameSession && seconds > 60 && (moving || lastMoving) {
            gaps += 1
            longestGap = max(longestGap, Int(seconds.rounded(.up)))
        }
        if !sameSession || !moving || seconds > 60 || evidence?.breakBefore != nil {
            movingRun = 0
        }
        if moving {
            movingRun += 1
            if movingRun == 2 { trips += 1 }
        }
        lastEpoch = item.epoch
        lastObservation = sample.observedAt
        lastMoving = moving
    }

    func text(build: String) -> String {
        """
        Keepsake Tracking · build \(build) · last \(days) days
        Sessions with saves: \(sessions)
        Estimated trip segments: \(trips)
        Saved observations: \(saved) · precise: \(precise) · missing metadata: \(missing)
        Received in background: \(background) · power conservation: \(conserving)
        Gaps over 60s next to movement: \(gaps) · longest: \(longestGap)s
        Break markers: resumed \(resumes), signal loss \(signalLosses), time gap \(timeBreaks), jump \(jumps)
        Saved labels: \(Movement.allCases.map { "\($0.rawValue) \(modes[$0, default: 0])" }.joined(separator: ", "))
        Segments require consecutive precise moving fixes. Gaps may include stops. No lock, coverage or battery inference.
        """
    }
}

struct TrackingPolicy {
    enum Decision {
        case save(RouteSample)
        case redundant
        case rejected
    }

    private var committed: RouteSample?
    private var previous: RouteSample?
    private var suspect: RouteSample?
    private var suspectSince: Date?
    private var askedAt: Date?
    private var speedAnchor: RouteSample?
    private var candidate = Movement.unknown
    private var candidateSince = Date.distantPast
    private var movement = Movement.unknown
    private var pendingBreak: TrackingEvidence.Break?
    private var lastDelayed: Date?
    private let startedAt: Date

    init(startedAt: Date, resuming: Bool) {
        self.startedAt = startedAt
        pendingBreak = resuming ? .resumed : .start
    }

    mutating func unavailable() {
        pendingBreak = pendingBreak ?? .signalLoss
        resetMotion()
    }

    /// The stream was restarted inside the same recording.
    mutating func resumed() {
        pendingBreak = .resumed
        resetMotion()
    }

    /// Someone asked where the phone is now, so the next good fix counts even if nothing moved. iOS often answers with
    /// one from just before. A group you began to share with at this moment may not see that, so it isn't the answer.
    mutating func saveNext(from time: Date) { askedAt = time }

    private func isAnswer(_ sample: RouteSample) -> Bool { askedAt.map { sample.observedAt >= $0 } ?? false }

    mutating func confirm(_ sample: RouteSample) {
        if sample.tracking?.quality == .delayed {
            lastDelayed = sample.observedAt
        }
        committed = sample
        pendingBreak = nil
        if sample.tracking?.quality != .delayed, isAnswer(sample) { askedAt = nil }
    }

    mutating func evaluate(_ input: RouteSample, receivedAt now: Date, conditions: TrackingConditions) -> Decision {
        let age = now.timeIntervalSince(input.observedAt)
        guard input.isValid, age.isFinite, age >= -2, input.observedAt >= startedAt,
              input.observedAt > (previous?.observedAt ?? .distantPast) else { return .rejected }
        var sample = input
        let quality: TrackingEvidence.Quality
        if age > 30 {
            quality = .delayed
        } else if !conditions.precise {
            quality = .approximate
        } else if sample.horizontalAccuracy > (previous?.tracking?.quality == .precise ? 65 : 50) {
            quality = .weak
        } else {
            quality = .precise
        }

        if quality == .delayed {
            if let lastDelayed, sample.observedAt.timeIntervalSince(lastDelayed) < 5 { return .redundant }
        }
        if let lastQuality = committed?.tracking?.quality, (lastQuality == .precise) != (quality == .precise) {
            pendingBreak = pendingBreak ?? .signalLoss
        }
        if let previous, sample.observedAt.timeIntervalSince(previous.observedAt) > 60 {
            if Self.restedInPlace(from: previous, to: sample) {
                // Core Location goes quiet while the phone lies still. That is a stop, not lost time.
                speedAnchor = nil
            } else {
                pendingBreak = pendingBreak ?? .timeGap
                resetMotion()
            }
        }
        if quality == .precise, let previous, previous.tracking?.quality == .precise,
           !Self.plausible(from: previous, to: sample) {
            let since = suspectSince ?? sample.observedAt
            suspectSince = since
            let corroborated = suspect.map { Self.plausible(from: $0, to: sample) } ?? false
            guard corroborated || sample.observedAt.timeIntervalSince(since) >= 30 else {
                suspect = sample
                return .rejected
            }
            pendingBreak = .implausibleJump
            resetMotion()
        }
        suspect = nil
        suspectSince = nil
        var confidence = TrackingEvidence.Confidence.low
        var assisted = false
        if quality == .precise {
            (confidence, assisted) = classify(sample, motion: conditions.motion)
        } else {
            resetMotion()
        }
        sample.tracking = TrackingEvidence(
            receivedAt: now, quality: quality, movement: movement, confidence: confidence,
            motionAssisted: assisted, breakBefore: pendingBreak, background: conditions.background,
            conservingPower: conditions.conserve
        )
        previous = sample
        guard !isAnswer(sample), let committed, let last = committed.tracking,
              last.quality == quality, last.movement == movement,
              last.conservingPower == conditions.conserve,
              sample.isStationary == committed.isStationary else { return .save(sample) }
        let elapsed = sample.observedAt.timeIntervalSince(committed.observedAt)
        if quality != .precise {
            let interval: TimeInterval = quality == .delayed ? 5 : 30
            return pendingBreak != nil || elapsed >= interval || sample.horizontalAccuracy < committed.horizontalAccuracy * 0.6
                ? .save(sample) : .redundant
        }
        if pendingBreak != nil || sample.horizontalAccuracy < committed.horizontalAccuracy * 0.5 {
            return .save(sample)
        }
        let distance = Self.distance(committed, sample)
        let uncertainty = max(sample.horizontalAccuracy, committed.horizontalAccuracy)
        if movement == .stationary {
            let interval: TimeInterval = conditions.conserve ? 300 : 120
            return elapsed >= interval || distance > max(25, 2 * uncertainty) ? .save(sample) : .redundant
        }
        if let before = committed.course, let after = sample.course,
           (sample.courseAccuracy ?? 360) <= 25, (committed.courseAccuracy ?? 360) <= 25,
           distance > max(4, uncertainty * 0.5), abs(before - after) >= 25, abs(before - after) <= 335 {
            return .save(sample)
        }
        let fast = movement == .automotive || movement == .cycling
        let spacing: Double = fast ? 25 : 10
        return elapsed >= (fast ? 5 : 10) || distance >= max(spacing, uncertainty)
            ? .save(sample) : .redundant
    }

    private mutating func resetMotion() {
        candidate = .unknown
        movement = .unknown
        speedAnchor = nil
    }

    private mutating func classify(
        _ sample: RouteSample, motion: MotionHint?
    ) -> (TrackingEvidence.Confidence, Bool) {
        var speed: Double?
        if let measured = sample.speed, (sample.speedAccuracy ?? .infinity) <= 1.5 {
            speed = measured
        }
        if let anchor = speedAnchor {
            let dt = sample.observedAt.timeIntervalSince(anchor.observedAt)
            if dt >= 6 {
                let distance = Self.distance(anchor, sample)
                if speed == nil, distance > anchor.horizontalAccuracy + sample.horizontalAccuracy {
                    speed = distance / dt
                }
                speedAnchor = sample
            }
        } else {
            speedAnchor = sample
        }

        let inferred: Movement
        var assisted = false
        var certainty = TrackingEvidence.Confidence.low
        if let motion, motion.since <= sample.observedAt, motion.confidence != .low,
           motion.movement != .unknown, Self.consistent(motion.movement, speed: speed, stationary: sample.isStationary) {
            inferred = motion.movement
            assisted = true
            certainty = motion.confidence
        } else if sample.isStationary && (speed ?? 0) < 0.8 {
            inferred = .stationary
            certainty = .medium
        } else if let speed {
            switch speed {
            case 0..<0.35: inferred = .stationary
            case 0.6..<2.3: inferred = .walking
            case 2.3..<4.7: inferred = .running
            case 4.7..<10: inferred = .cycling
            case 10...: inferred = .automotive
            default: inferred = .unknown
            }
        } else {
            inferred = .unknown
        }

        if candidate != inferred {
            candidate = inferred
            candidateSince = sample.observedAt
        }
        let duration = sample.observedAt.timeIntervalSince(candidateSince)
        let stopped = inferred == .stationary
        let dwell: TimeInterval = stopped ? (movement == .automotive ? 45 : 20) : 5
        if movement == .stationary && !stopped {
            movement = .unknown
        }
        // A car creeping through a jam moves at walking pace, so leaving the vehicle label takes longer than entering it.
        let leavingVehicle: TimeInterval = stopped ? 25 : 90
        if movement == .automotive, !assisted, inferred != .automotive, duration < leavingVehicle {
            return (.low, false)
        }
        if (assisted && certainty == .high && !stopped) || (stopped && sample.isStationary)
            || duration >= dwell {
            movement = inferred
        }
        if inferred != movement || movement == .unknown { return (.low, false) }
        return (certainty, assisted)
    }

    private static func consistent(_ activity: Movement, speed: Double?, stationary: Bool) -> Bool {
        if stationary && activity != .stationary && activity != .automotive { return false }
        guard let speed else { return true }
        switch activity {
        case .stationary: return speed < 0.8
        case .walking: return speed < 3.5
        case .running: return speed < 9
        case .cycling: return speed < 25
        case .automotive: return true
        case .unknown: return false
        }
    }

    private static func distance(_ a: RouteSample, _ b: RouteSample) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private static func restedInPlace(from a: RouteSample, to b: RouteSample) -> Bool {
        (a.isStationary || a.tracking?.movement == .stationary)
            && distance(a, b) <= max(100, a.horizontalAccuracy + b.horizontalAccuracy)
    }

    private static func plausible(from a: RouteSample, to b: RouteSample) -> Bool {
        let dt = b.observedAt.timeIntervalSince(a.observedAt)
        guard dt > 0 else { return false }
        let slack = a.horizontalAccuracy + b.horizontalAccuracy
        let moved = distance(a, b)
        if moved <= 100 * dt + slack { return true }
        // Fast trains and flights: believe the jump only when the measured speed explains it.
        guard let speed = b.speed, (b.speedAccuracy ?? .infinity) <= 10, speed <= 350 else { return false }
        return moved <= 1.3 * speed * dt + slack
    }
}
