/// Decides when a silent location stream is worth restarting. Core Location goes quiet on purpose
/// while the phone lies still, so silence alone is not a fault.
struct StreamWatch {
    typealias Instant = ContinuousClock.Instant

    /// The last thing the stream said was that the phone is still.
    private(set) var isResting = false
    private var lastHeard: Instant
    private var lastStart: Instant
    private var fruitless = 0

    init(at now: Instant) {
        lastHeard = now
        lastStart = now
    }

    mutating func started(at now: Instant) { lastStart = now }

    mutating func heard(at now: Instant, resting: Bool) {
        lastHeard = now
        isResting = resting
        fruitless = 0
    }

    func silence(at now: Instant) -> Duration { lastHeard.duration(to: now) }

    /// `woken` means there is a reason to expect news: iOS saw the phone move, or someone opened the app.
    mutating func shouldRestart(at now: Instant, woken: Bool) -> Bool {
        guard woken || !isResting, silence(at: now) >= .seconds(woken ? 30 : 90) else { return false }
        let spacing = woken ? 30 : [60, 120, 300, 600][min(fruitless, 3)]
        guard lastStart.duration(to: now) >= .seconds(spacing) else { return false }
        fruitless += 1
        return true
    }
}
