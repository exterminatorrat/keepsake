import Foundation

/// Every date, timer and wait of the tracker goes through here, so a test can play a whole month in seconds.
struct TrackingClock: Sendable {
    var date: @Sendable () -> Date = { .now }
    var instant: @Sendable () -> ContinuousClock.Instant = { .now }
    var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
}
