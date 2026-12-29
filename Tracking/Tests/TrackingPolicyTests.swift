import Foundation
import Testing
@testable import KeepsakeTracking

struct TrackingPolicyTests {
    private let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
    private let recording = UUID()

    private func fix(_ second: Int, _ meters: Double, speed: Double = 1.5, accuracy: Double = 5,
                     stationary: Bool = false, course: Double = 0) -> RouteSample {
        RouteSample(
            recordingID: recording, observedAt: start.addingTimeInterval(Double(second)),
            latitude: meters / 111_320, longitude: 0, horizontalAccuracy: accuracy,
            speed: speed, speedAccuracy: 0.2, course: course, courseAccuracy: 5, isStationary: stationary
        )
    }

    private func conditions(low: Bool = false, precise: Bool = true, hint: Movement? = nil) -> TrackingConditions {
        TrackingConditions(
            precise: precise, background: true, lowPower: low, lowBattery: false, thermalPressure: false,
            motion: hint.map { MotionHint(movement: $0, confidence: .high, since: start) }
        )
    }

    private func saved(
        _ input: RouteSample, _ policy: inout TrackingPolicy, low: Bool = false, delay: Double = 0,
        precise: Bool = true, hint: Movement? = nil
    ) -> RouteSample? {
        let decision = policy.evaluate(
            input, receivedAt: input.observedAt.addingTimeInterval(delay),
            conditions: conditions(low: low, precise: precise, hint: hint)
        )
        guard case .save(let sample) = decision else { return nil }
        policy.confirm(sample)
        return sample
    }

    @Test func reportSeparatesRecordingsAndIgnoresStationarySilence() {
        var report = TrackingReport(days: 7)
        let secondRecording = UUID()
        for (index, second) in [0, 60, 300, 305, 310, 700, 705].enumerated() {
            let id = index < 2 ? recording : secondRecording
            let stationary = index == 4 || index == 5
            var sample = RouteSample(recordingID: id, observedAt: start.addingTimeInterval(Double(second)),
                                     latitude: 0, longitude: 0, horizontalAccuracy: 5, isStationary: stationary)
            if index != 6 {
                sample.tracking = TrackingEvidence(
                    receivedAt: sample.observedAt, quality: index == 3 ? .weak : .precise,
                    movement: stationary ? .stationary : .walking, confidence: .low,
                    motionAssisted: false, breakBefore: nil, background: false, conservingPower: true
                )
            }
            report.add(CaptureSampleEnvelope(sample: sample, epoch: CaptureEpoch(recordingID: id, revision: 1),
                                             sequence: Int64(index + 1)))
        }
        #expect(report.sessions == 2 && report.saved == 7)
        #expect(report.trips == 1 && report.gaps == 0)
        #expect(report.text(build: "3").contains("missing metadata: 1"))
    }

    @Test(arguments: [Movement.walking, .running, .cycling, .automotive, .stationary])
    func classifiesSustainedMovementWithAndWithoutMotion(_ mode: Movement) throws {
        let speeds: [Movement: Double] = [.walking: 1.4, .running: 3, .cycling: 6, .automotive: 16, .stationary: 0]
        let speed = try #require(speeds[mode])
        for assisted in [false, true] {
            var policy = TrackingPolicy(startedAt: start, resuming: false)
            var last: RouteSample?
            for second in 0...30 {
                let sample = fix(second, speed * Double(second), speed: speed)
                if let output = saved(sample, &policy, hint: assisted ? mode : nil) { last = output }
            }
            #expect(last?.tracking?.movement == mode)
            #expect(last?.tracking?.motionAssisted == assisted)
            #expect(last?.tracking?.confidence == (assisted ? .high : .low))
        }
    }

    @Test func badDataCannotAdvanceLivePositionOrFakeAStop() throws {
        var policy = TrackingPolicy(startedAt: start, resuming: false)
        #expect(saved(fix(-2, 0), &policy) == nil)
        #expect(saved(fix(0, 0), &policy)?.tracking?.breakBefore == .start)
        #expect(saved(fix(0, 0), &policy) == nil)
        #expect(saved(fix(1, 5000), &policy) == nil)
        #expect(saved(fix(2, 3, accuracy: -1), &policy) == nil)
        #expect(saved(fix(3, 4), &policy, delay: -10) == nil)
        let degraded = saved(fix(4, 6, accuracy: 150, stationary: true), &policy)
        #expect(degraded?.tracking?.quality == .weak)
        #expect(degraded?.tracking?.movement == .unknown)
        #expect(saved(fix(5, 7), &policy, precise: false)?.tracking?.quality == .approximate)
        #expect(saved(fix(6, 9), &policy, delay: 50)?.tracking?.quality == .delayed)
        let recovery = saved(fix(57, 24), &policy, low: true)
        #expect(recovery?.tracking?.breakBefore == .signalLoss)
        #expect(recovery?.tracking?.quality == .precise)
        #expect(saved(fix(130, 110), &policy)?.tracking?.breakBefore == .timeGap)
        #expect(saved(fix(131, 8000), &policy) == nil)
        #expect(saved(fix(132, 8001), &policy)?.tracking?.breakBefore == .implausibleJump)
    }

    @Test func eventBoundariesDoNotWaitForHeartbeat() {
        var policy = TrackingPolicy(startedAt: start, resuming: true)
        #expect(saved(fix(0, 0), &policy, hint: .walking)?.tracking?.breakBefore == .resumed)
        #expect(saved(fix(1, 1), &policy, hint: .walking) == nil)
        #expect(saved(fix(4, 6, course: 90), &policy, hint: .walking) != nil)
        policy.unavailable()
        #expect(saved(fix(5, 7), &policy, hint: .walking)?.tracking?.breakBefore == .signalLoss)
        #expect(saved(fix(6, 8), &policy, low: true, hint: .walking) != nil)
        #expect(saved(fix(7, 10, speed: 14), &policy, low: true, hint: .automotive)?.tracking?.movement == .automotive)
        for second in 8...16 {
            let stop = saved(fix(second, 10, speed: 0), &policy, low: true)
            #expect(stop?.tracking?.movement != .stationary)
        }
    }

    @Test func repeatedReducedAccuracyIsOneUnknownSpan() throws {
        var policy = TrackingPolicy(startedAt: start, resuming: false)
        _ = saved(fix(0, 0), &policy)
        let first = try #require(saved(fix(1, 1), &policy, precise: false))
        let next = try #require(saved(fix(31, 31), &policy, precise: false))
        let last = try #require(saved(fix(61, 61), &policy, precise: false))
        #expect(first.tracking?.breakBefore == .signalLoss)
        #expect(next.tracking?.breakBefore == nil)
        #expect(last.tracking?.breakBefore == nil)
        #expect(saved(fix(62, 62), &policy)?.tracking?.breakBefore == .signalLoss)
    }

    @Test func aFixFromBeforeTheQuestionIsNotTheAnswer() {
        var policy = TrackingPolicy(startedAt: start, resuming: false)
        func resting(_ second: Int) -> Bool { saved(fix(second, 0, speed: 0, stationary: true), &policy) != nil }
        #expect(resting(0) && !resting(10))
        policy.saveNext(from: start.addingTimeInterval(20))
        #expect(!resting(19) && resting(21) && !resting(22))
    }

    @Test func stationarySoakAndMoveOut() {
        for low in [false, true] {
            var policy = TrackingPolicy(startedAt: start, resuming: false)
            var writes = 0
            for second in 0..<86_400 {
                let sample = fix(second, Double(second % 4), speed: 0, stationary: true)
                if saved(sample, &policy, low: low) != nil { writes += 1 }
            }
            #expect(writes == (low ? 288 : 720))
            let exit = saved(fix(86_400, 5), &policy, low: low)
            #expect(exit != nil)
            #expect(exit?.tracking?.movement != .stationary)
        }
    }

    @Test func powerModesPreserveMovingRouteAndBoundWrites() {
        for speed in [1.4, 3, 6, 16] {
            var sequences: [[Int]] = []
            for low in [false, true] {
                var policy = TrackingPolicy(startedAt: start, resuming: false)
                var times: [Int] = []
                for second in 0..<3600 {
                    if saved(fix(second, speed * Double(second), speed: speed), &policy, low: low) != nil {
                        times.append(second)
                    }
                }
                #expect(times.first == 0)
                #expect(times.count < 2000)
                #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 <= 10 })
                sequences.append(times)
            }
            #expect(sequences[0] == sequences[1])
        }
    }

    @Test func batteryAndThermalPressureDoNotSuppressReacquisition() throws {
        for lowBattery in [false, true] {
            let conditions = TrackingConditions(
                precise: true, background: true, lowPower: false, lowBattery: lowBattery,
                thermalPressure: !lowBattery, motion: nil
            )
            var policy = TrackingPolicy(startedAt: start, resuming: false)
            let first = fix(0, 0, speed: 0, stationary: true)
            guard case .save(let anchor) = policy.evaluate(first, receivedAt: start, conditions: conditions) else {
                Issue.record("Missing initial stationary sample")
                continue
            }
            #expect(anchor.tracking?.conservingPower == true)
            policy.confirm(anchor)
            policy.unavailable()
            let exit = fix(4, 3, speed: 1.4)
            guard case .save(let next) = policy.evaluate(exit, receivedAt: exit.observedAt, conditions: conditions) else {
                Issue.record("Missing recovery")
                continue
            }
            #expect(next.tracking?.breakBefore == .signalLoss)
            #expect(next.tracking?.movement != .stationary)
        }
    }
}
