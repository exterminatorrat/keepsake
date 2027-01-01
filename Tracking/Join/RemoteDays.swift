import Foundation
import KeepsakeSync

/// Someone else's days, read from the server by the same rules as your own days on this iPhone.
@MainActor
final class RemoteDays: SavedHistory {
    typealias Fetch = @MainActor (_ from: Date, _ to: Date) async throws -> [LocationPoint]

    private struct Read {
        var points: [LocationPoint]
        var full: Date
        /// How new their latest place was when this was read.
        var seen: Date?
        var journal: DayJournal
    }

    /// Late points can arrive for any day, whenever a phone gets its connection back.
    private static let rereads: TimeInterval = 5 * 60
    /// Long enough to hold the last point before a night's rest.
    private static let lead: TimeInterval = 12 * 3600

    private let fetch: Fetch
    private let seen: @MainActor () -> Date?
    private let now: () -> Date
    private var reads: [Date: Read] = [:]

    init(fetch: @escaping Fetch, seen: @escaping @MainActor () -> Date?, now: @escaping () -> Date = { .now }) {
        self.fetch = fetch
        self.seen = seen
        self.now = now
    }

    func journal(on day: Date, calendar: Calendar) async throws -> DayJournal {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { return .empty }
        let now = now(), seen = seen(), old = reads[interval.start]
        let isToday = interval.contains(now)
        let isFresh = old.map { now.timeIntervalSince($0.full) < Self.rereads } ?? false
        if let old, isFresh, !isToday || old.seen == seen { return old.journal }

        // While they move, only the newest minutes are worth asking for again.
        let start = interval.start.addingTimeInterval(-Self.lead)
        let from = isFresh ? old?.points.last.map { max(start, $0.observedAt.addingTimeInterval(-600)) } ?? start : start
        var points = try await fetch(from, interval.end)
        if from > start, let old { points = old.points.filter { $0.observedAt < from } + points }
        // One point from before midnight is enough to know where the day began.
        if let first = points.firstIndex(where: { $0.observedAt >= interval.start }) { points.removeFirst(max(0, first - 1)) }
        else { points.removeFirst(max(0, points.count - 1)) }

        let journal: DayJournal
        if let old, old.points == points { journal = old.journal } else {
            let samples = Self.samples(points)
            let timeline = await Task.detached(priority: .userInitiated) {
                DayTimeline(samples: samples, in: interval, isOpen: isToday)
            }.value
            journal = DayJournal(timeline, lastSample: samples.last?.sample)
        }
        if reads.count > 40 { reads = reads.filter { $0.key > interval.start.addingTimeInterval(-3 * 86400) } }
        reads[interval.start] = Read(points: points, full: from == start ? now : old?.full ?? now, seen: seen, journal: journal)
        return journal
    }

    /// The tracker's own shape, so one set of rules reads everybody's day.
    nonisolated static func samples(_ points: [LocationPoint]) -> [CaptureSampleEnvelope] {
        let recording = UUID()
        return points.enumerated().map { index, point in
            var sample = RouteSample(
                id: point.id, recordingID: recording, observedAt: point.observedAt, latitude: point.latitude, longitude: point.longitude,
                horizontalAccuracy: point.horizontalAccuracy, altitude: point.altitude, verticalAccuracy: point.verticalAccuracy,
                // Only speeds the phone trusted are sent.
                speed: point.speed, speedAccuracy: point.speed.map { _ in 1 }, course: point.course, isStationary: point.stationary
            )
            let movement = point.movement.flatMap(Movement.init(rawValue:)) ?? .unknown
            sample.tracking = TrackingEvidence(
                receivedAt: point.observedAt, quality: point.quality.flatMap(TrackingEvidence.Quality.init(rawValue:)) ?? .precise,
                movement: movement, confidence: .medium, motionAssisted: movement != .unknown,
                breakBefore: point.breakBefore.flatMap(TrackingEvidence.Break.init(rawValue:)), background: false, conservingPower: false
            )
            return CaptureSampleEnvelope(sample: sample, epoch: CaptureEpoch(recordingID: recording, revision: 0), sequence: Int64(index + 1))
        }
    }
}

/// What the tracker saved, in the shape the queue sends.
struct TrackerFeed: LocationFeed {
    let tracker: TrackingService

    func points(after sequence: Int64, limit: Int) async throws -> [SavedPoint] {
        try await tracker.savedSamples(after: sequence, limit: min(256, limit)).map { SavedPoint(sequence: $0.sequence, point: Self.point($0.sample)) }
    }

    func state() async throws -> FeedState {
        let state = try await tracker.savedState()
        return FeedState(lastSequence: state.lastSequence, clearedThrough: state.clearedThroughSequence)
    }

    static func point(_ sample: RouteSample) -> LocationPoint {
        let evidence = sample.tracking
        // A phone reports a speed even when it is guessing. The others only get one it stands behind.
        let isTrusted = (sample.speedAccuracy ?? .infinity) <= 3
        return LocationPoint(
            id: sample.id, recordingID: sample.recordingID, observedAt: sample.observedAt,
            latitude: sample.latitude, longitude: sample.longitude, horizontalAccuracy: sample.horizontalAccuracy,
            altitude: sample.altitude, verticalAccuracy: sample.verticalAccuracy, speed: isTrusted ? sample.speed : nil, course: sample.course,
            stationary: sample.isStationary, quality: evidence?.quality.rawValue, movement: evidence?.movement.rawValue,
            breakBefore: evidence?.breakBefore?.rawValue
        )
    }
}
