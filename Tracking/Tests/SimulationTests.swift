import Foundation
import Testing
@testable import KeepsakeTracking

private let simulatedRuns = ProcessInfo.processInfo.environment["SIMULATED_RUNS"].flatMap { UInt64($0) } ?? 0

/// Whole simulated days on the app's real protected store. The large runs, with the stand-in store, are in
/// `Tracking/Simulation`. A run keeps the main thread busy, so it only starts when asked:
/// `TEST_RUNNER_SIMULATED_RUNS=1 xcodebuild test -only-testing:TrackingTests/SimulationTests …`
@MainActor
@Suite(.serialized, .enabled(if: simulatedRuns > 0))
struct SimulationTests {
    @Test(arguments: SimulatedScenario.allCases)
    func keepsRecordingOnTheRealStore(_ scenario: SimulatedScenario) throws {
        // The store compares some of its own dates with the real clock, so the days end now.
        let days = scenario == .unopenedForWeeks ? 7 : min(scenario.days, 3), began = ContinuousClock.now
        let start = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 / 86_400).rounded(.down) * 86_400 - Double(days) * 86_400)
        var total = SimulationScore()
        for seed in 1...simulatedRuns { total.add(try scenario.run(seed: seed, start: start, days: days)) }
        print("SIMULATED \(scenario.rawValue) in \(ContinuousClock.now - began)\n\(total.summary)")
        #expect(total.saved > 0)
        #expect(total.lost == 0 && total.repeated == 0 && total.outOfOrder == 0 && total.afterStop == 0 && total.invented == 0)
        #expect(total.unrecovered == 0)
        // The other marks are averages over many phones. A few runs can only show that nothing is badly wrong.
        if scenario != .clockMoves { #expect(total.worstCovered >= 0.9) }
    }
}
