import Foundation

/// The last known place, always with its real age.
struct TrackedPosition: Equatable, Sendable {
    enum Freshness: Sendable { case live, recent, old }

    let sample: RouteSample

    var quality: TrackingEvidence.Quality? { sample.tracking?.quality }
    var movement: Movement { sample.tracking?.movement ?? .unknown }
    var confidence: TrackingEvidence.Confidence { sample.tracking?.confidence ?? .low }

    func age(at now: Date) -> TimeInterval { max(0, now.timeIntervalSince(sample.observedAt)) }

    func freshness(at now: Date) -> Freshness {
        switch age(at: now) {
        case ..<60: .live
        case ..<900: .recent
        default: .old
        }
    }
}

struct TrackingHealth: Equatable, Sendable {
    enum Status: Sendable { case off, starting, recording, waitingForLocation, interrupted, needsAttention }

    /// Most important first. The person can fix each one.
    enum Issue: Sendable, CaseIterable {
        case locationServicesOff, noAlwaysAccess, storageLocked, storageUnverified, clockMovedBack
        case preciseOff, backgroundRefreshOff

        /// Nothing can be saved until this is fixed.
        var stopsRecording: Bool { self != .preciseOff && self != .backgroundRefreshOff }
    }

    let status: Status
    let issues: [Issue]
    /// Worth showing, but not a fault. Recording continues.
    let isLowPower: Bool
}

struct SavedState: Equatable, Sendable {
    /// Highest sequence ever used. It never goes down, not even after a clear.
    let lastSequence: Int64
    /// Everything up to here was cleared.
    let clearedThroughSequence: Int64
}

enum SavedEvent: Equatable, Sendable {
    /// Only a nudge. Read from your bookmark.
    case saved
    case cleared(at: Date)
    /// iOS woke the app because the phone moved. There may be nothing new, but it is a chance to send what waits.
    case woke
}
