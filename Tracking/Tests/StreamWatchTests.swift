import Testing
@testable import KeepsakeTracking

struct StreamWatchTests {
    private let start = ContinuousClock.now

    private func at(_ seconds: Int) -> ContinuousClock.Instant { start + .seconds(seconds) }

    private func restarts(_ watch: inout StreamWatch, at time: ContinuousClock.Instant, woken: Bool) -> Bool {
        watch.shouldRestart(at: time, woken: woken)
    }

    @Test func silenceWhileMovingRestartsAndThenBacksOff() {
        var watch = StreamWatch(at: start)
        watch.heard(at: at(10), resting: false)
        #expect(!restarts(&watch, at: at(70), woken: false))
        var times: [Int] = []
        for second in stride(from: 100, through: 3700, by: 10) where watch.shouldRestart(at: at(second), woken: false) {
            times.append(second)
            watch.started(at: at(second))
        }
        #expect(times.first == 100)
        #expect(zip(times, times.dropFirst()).map { $1 - $0 }.prefix(5) == [120, 300, 600, 600, 600])
        watch.heard(at: at(3710), resting: false)
        #expect(restarts(&watch, at: at(3800), woken: false))
    }

    @Test func silenceAtRestIsNormalUntilSomethingMoves() {
        var watch = StreamWatch(at: start)
        watch.heard(at: at(5), resting: true)
        #expect(!restarts(&watch, at: at(30_000), woken: false))
        #expect(!restarts(&watch, at: at(20), woken: true))
        #expect(restarts(&watch, at: at(30_000), woken: true))
        watch.started(at: at(30_000))
        #expect(!restarts(&watch, at: at(30_010), woken: true))
    }
}
