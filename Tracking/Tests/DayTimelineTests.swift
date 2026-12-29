import CoreLocation
import Foundation
import Testing
@testable import KeepsakeTracking

/// Made-up days near 0°, 0°: a phone moves along a known schedule, its noisy fixes go through the real
/// save policy, and the result is compared with what really happened minute by minute.
struct DayTimelineTests {
    @Test(arguments: [true, false], [UInt64(1), 2, 3, 4, 5, 6])
    func tellsDrivingFromWalkingAcrossAMixedDay(motion: Bool, seed: UInt64) throws {
        let day = SimulatedDay.mixed(motion: motion, seed: seed)
        let timeline = day.timeline()
        let score = day.score(timeline)
        #expect(score.walkingAsVehicle <= 0.03 && score.vehicleAsWalking <= 0.03)
        #expect(score.correct >= 0.93)
        #expect(score.confidentlyWrong <= 0.02)
        #expect(timeline.totals.drives == 2)
        #expect(timeline.totals.gaps == 0)
        #expect(timeline.totals.places == 4)
        for (mode, metres) in day.distances where mode == .walking || mode == .vehicle {
            let measured = timeline.totals.travel[mode]?.distance ?? 0
            #expect(abs(measured - metres) <= metres * 0.12, "\(mode) \(measured) of \(metres)")
        }
    }

    @Test(arguments: [true, false], [UInt64(1), 2, 3])
    func poorSignalKeepsWalksAndDrivesApartButSaysItIsLessSure(motion: Bool, seed: UInt64) {
        var day = SimulatedDay.mixed(motion: motion, seed: seed)
        day.streetCanyon = true
        let timeline = day.timeline()
        let score = day.score(timeline)
        #expect(score.walkingAsVehicle <= 0.05 && score.vehicleAsWalking <= 0.05)
        #expect(score.confidentlyWrong <= 0.02)
        #expect(motion || timeline.trips.filter { $0.mode == .walking }.allSatisfy { $0.confidence != .high })
    }

    @Test(arguments: [true, false])
    func trafficJamStaysPartOfTheDrive(motion: Bool) throws {
        var day = SimulatedDay(motion: motion, seed: 11)
        day.stay(20)
        day.drive(6, 13)
        day.jam(18)
        day.drive(6, 13)
        day.stay(30)
        let trips = day.timeline().trips
        #expect(trips.map(\.mode) == [.vehicle])
        #expect(try #require(trips.first).isDrive)
    }

    @Test(arguments: [true, false])
    func walkingToAndFromTheCarIsNotDriving(motion: Bool) {
        var day = SimulatedDay(motion: motion, seed: 12)
        day.stay(20)
        day.walk(8)
        day.drive(15, 14)
        day.walk(7)
        day.stay(30)
        #expect(day.timeline().trips.map(\.mode) == [.walking, .vehicle, .walking])
    }

    @Test func aShortStopStaysInTheDriveAndALongOneIsAPlace() {
        var day = SimulatedDay(motion: true, seed: 13)
        day.stay(20)
        day.drive(10, 14)
        day.stay(7)
        day.drive(10, 14)
        day.stay(40)
        day.drive(8, 14)
        day.stay(20)
        let timeline = day.timeline()
        #expect(timeline.trips.map(\.mode) == [.vehicle, .vehicle])
        #expect(timeline.trips.first?.pauses.count == 1)
        #expect(timeline.stays.count == 3)
    }

    @Test func aTunnelIsBridgedButMarkedAsUnrecorded() throws {
        var day = SimulatedDay(motion: false, seed: 14)
        day.stay(20)
        day.drive(10, 15)
        day.silence(6, 15)
        day.drive(10, 15)
        day.stay(20)
        let timeline = day.timeline()
        let trip = try #require(timeline.trips.first)
        #expect(timeline.trips.count == 1 && timeline.totals.gaps == 0)
        #expect(trip.lines.count == 2)
        #expect((300...420).contains(trip.unrecordedTime))
    }

    @Test func missingTimeIsAGapAndNotATrip() throws {
        var day = SimulatedDay(motion: true, seed: 15)
        day.stay(20)
        day.drive(10, 15)
        day.silence(45, 12)
        day.drive(10, 15)
        day.stay(20)
        let timeline = day.timeline()
        let gap = try #require(timeline.gaps.first)
        #expect(timeline.gaps.count == 1 && gap.reason == .noLocation)
        #expect(abs(gap.duration - 45 * 60) < 90)
        #expect(timeline.trips.count == 2)
        #expect(timeline.trips.allSatisfy { $0.unrecordedTime == 0 })
    }

    @Test func aNewRecordingNeverJoinsTheOldOne() {
        var day = SimulatedDay(motion: true, seed: 16)
        day.drive(10, 15)
        day.newRecording()
        day.drive(10, 15)
        let timeline = day.timeline()
        #expect(timeline.trips.count == 2)
        #expect(timeline.gaps.map(\.reason) == [.notRecording])
    }

    @Test(arguments: [true, false])
    func aQuietPhoneAtHomeIsOneStay(motion: Bool) throws {
        var day = SimulatedDay(motion: motion, seed: 17)
        day.walk(10)
        day.stay(420)
        day.walk(10)
        let timeline = day.timeline()
        let stay = try #require(timeline.stays.first)
        #expect(timeline.stays.count == 1 && timeline.trips.count == 2 && timeline.gaps.isEmpty)
        #expect(abs(stay.duration - 420 * 60) < 240)
        #expect(stay.confidence == .high)
    }

    @Test func closedAppAtTheSamePlaceIsAStayWeAreUnsureOf() throws {
        var day = SimulatedDay(motion: true, seed: 18)
        day.stay(15)
        day.closed(180)
        day.stay(15)
        let timeline = day.timeline()
        let stay = try #require(timeline.stays.first)
        #expect(timeline.items.count == 1)
        #expect(stay.confidence == .low && stay.assumedTime > 170 * 60)
    }

    @Test func runningCyclingAndFlyingAreNamedWhenTheEvidenceIsThere() {
        var day = SimulatedDay(motion: true, seed: 19)
        day.stay(20)
        day.move(.running, 20, 3)
        day.stay(20)
        day.move(.cycling, 25, 5.5)
        day.stay(20)
        #expect(day.timeline().trips.map(\.mode) == [.running, .cycling])
        #expect(day.timeline().trips.allSatisfy { $0.confidence == .high })

        var flight = SimulatedDay(motion: false, seed: 20)
        flight.stay(30)
        flight.move(.vehicle, 60, 230)
        flight.stay(30)
        #expect(flight.timeline().trips.map(\.mode) == [.flight])
    }

    @Test func withoutMotionAccessWeSayLessAndNameTheAlternative() throws {
        var day = SimulatedDay(motion: false, seed: 21)
        day.stay(20)
        day.move(.cycling, 25, 5.5)
        day.stay(20)
        let trip = try #require(day.timeline().trips.first)
        #expect(trip.confidence != .high)
        #expect(trip.mode == .cycling ? trip.alternative == .vehicle : trip.alternative == .cycling)
    }

    @Test func daysAreCutAtMidnightAndTheSamePlaceKeepsItsNumber() throws {
        var day = SimulatedDay(motion: true, seed: 22)
        day.stay(120)
        day.walk(15)
        day.stay(60)
        day.walkBack(15)
        day.stay(120)
        let samples = day.samples()
        let start = SimulatedDay.start.addingTimeInterval(3600)
        let interval = DateInterval(start: start, end: SimulatedDay.start.addingTimeInterval(270 * 60))
        let timeline = DayTimeline(samples: samples, in: interval, isOpen: true)
        #expect(timeline.items.first?.start == interval.start)
        #expect(timeline.items.last?.end == interval.end)
        #expect(timeline.stays.map(\.placeIndex) == [0, 1, 0])
        #expect(timeline.stays.map(\.isOngoing) == [false, false, true])
        #expect(timeline.totals.places == 2)
        for (a, b) in zip(timeline.items, timeline.items.dropFirst()) { #expect(a.end == b.start) }
    }

    /// Wi-Fi positioning sometimes puts a phone in the next street for a moment.
    @Test(arguments: [true, false])
    func aPhoneThatJumpsIndoorsHasNotMoved(motion: Bool) {
        var day = SimulatedDay(motion: motion, seed: 31)
        day.stay(90)
        day.jump(280, seconds: 45)
        day.stay(60)
        day.jump(150, seconds: 5)
        day.stay(60)
        let timeline = day.timeline()
        #expect(timeline.trips.isEmpty)
        #expect(timeline.totals.places == 1)
    }

    @Test func aSteadyWalkStaysAWalkWhenTheMotionChipFeelsACar() {
        var day = SimulatedDay(motion: true, seed: 32)
        day.mistakesWalksForDrives = true
        day.stay(30)
        day.walk(14)
        day.stay(30)
        #expect(day.timeline().trips.map(\.mode) == [.walking])
    }

    @Test func roughFixesFillInAnUndergroundRideButNeverInventOne() {
        let recording = UUID()
        func timeline(_ metres: [Double]) -> DayTimeline {
            // Good points at both ends and only a rough one at each station in between.
            let points = metres.enumerated().map { index, x in
                CaptureSampleEnvelope(
                    sample: RouteSample(
                        recordingID: recording, observedAt: SimulatedDay.start.addingTimeInterval(Double(index) * 130),
                        latitude: 0, longitude: x / 111_195,
                        horizontalAccuracy: index < 4 || index > metres.count - 5 ? 10 : 300, isStationary: false
                    ),
                    epoch: CaptureEpoch(recordingID: recording, revision: 1), sequence: Int64(index + 1)
                )
            }
            return DayTimeline(
                samples: points, in: DateInterval(start: SimulatedDay.start, duration: 86400), isOpen: false
            )
        }
        let ride = [0.0, 0, 0, 0] + (1...9).map { Double($0) * 1500 } + [15_000, 15_000, 15_000, 15_000]
        #expect(abs(timeline(ride).totals.distance - 15_000) < 500)
        #expect(timeline(ride).trips.map(\.mode) == [.vehicle])
        #expect(timeline([0, 0, 0, 0, 2000, 0, 1500, 0, 0, 0, 0]).trips.isEmpty)
    }

    @Test func aJumpAndBackIsNoTripButAShortWalkIs() {
        let recording = UUID()
        typealias Place = (second: Double, metres: Double, speed: Double?)
        func trips(_ points: [Place]) -> [Trip] {
            let samples = points.enumerated().map { index, point in
                CaptureSampleEnvelope(
                    sample: RouteSample(
                        recordingID: recording, observedAt: SimulatedDay.start.addingTimeInterval(point.second),
                        latitude: 0, longitude: point.metres / 111_195, horizontalAccuracy: 20,
                        speed: point.speed, speedAccuracy: point.speed == nil ? nil : 0.5, isStationary: false
                    ),
                    epoch: CaptureEpoch(recordingID: recording, revision: 1), sequence: Int64(index + 1)
                )
            }
            return DayTimeline(
                samples: samples, in: DateInterval(start: SimulatedDay.start, duration: 86400), isOpen: false
            ).trips
        }
        let rest: [Place] = (0..<8).map { (1200 + Double($0) * 60, 0, nil) }
        // A few seconds long and hundreds of metres away, before there is a stop to compare it with.
        let jump: [Place] = [(0, 0, nil), (12, 0, nil), (24, 0, nil), (145, 263, nil), (152, 276, nil), (155, 277, nil),
                             (163, 28, nil), (173, 20, nil), (183, 0, nil)]
        #expect(trips(jump + rest).isEmpty)
        // The phone falls asleep on the jump and reports from home again hours later.
        let asleep: [Place] = (0..<8).map { (Double($0) * 60, 0, nil) } + [(432, 224, nil)]
        #expect(trips(asleep + rest.map { ($0.second + 9000, 0, nil) }).isEmpty)
        var walk: [Place] = [(0, 0, nil), (600, 0, nil)]
        for step in 0...20 { walk.append((700 + Double(step) * 10, Double(step) * 14, 1.4)) }
        for step in 1...20 { walk.append((900 + Double(step) * 10, 280 - Double(step) * 14, 1.4)) }
        #expect(!trips(walk + rest).isEmpty)
    }

    @Test func emptyAndSinglePointDaysHoldNothing() {
        let interval = DateInterval(start: SimulatedDay.start, duration: 86400)
        #expect(DayTimeline(samples: [], in: interval, isOpen: true).items.isEmpty)
        var day = SimulatedDay(motion: true, seed: 23)
        day.stay(1)
        #expect(DayTimeline(samples: Array(day.samples().prefix(1)), in: interval, isOpen: true).items.isEmpty)
    }

    @Test func onlyMainlandChinaIsShiftedForDrawing() {
        func moved(_ latitude: Double, _ longitude: Double) -> Double {
            let shown = MapCoordinate.display(latitude: latitude, longitude: longitude)
            return TrackCoordinate(latitude: latitude, longitude: longitude)
                .distance(to: TrackCoordinate(latitude: shown.latitude, longitude: shown.longitude))
        }
        let mainland = [
            (39.9, 116.4), (31.23, 121.47), (23.13, 113.26), (22.54, 114.06), (22.27, 113.57), (30.57, 104.07),
            (29.56, 106.55), (30.59, 114.31), (34.34, 108.94), (32.06, 118.8), (30.27, 120.15), (39.08, 117.2),
            (41.8, 123.43), (45.8, 126.53), (43.82, 125.32), (38.91, 121.6), (36.07, 120.38), (37.46, 121.44),
            (24.48, 118.09), (26.07, 119.3), (24.87, 118.68), (23.35, 116.68), (20.04, 110.2), (18.25, 109.5),
            (22.82, 108.32), (21.48, 109.12), (25.04, 102.71), (22.0, 100.8), (24.01, 97.85), (26.65, 106.63),
            (29.65, 91.1), (29.27, 88.88), (36.62, 101.78), (36.06, 103.83), (38.49, 106.23), (40.84, 111.75),
            (43.83, 87.62), (39.47, 75.99), (43.92, 81.32), (46.75, 82.98), (47.85, 88.14), (50.25, 127.53),
            (40.12, 124.39), (42.9, 129.5), (49.21, 119.77), (30.0, 122.2)
        ]
        for city in mainland { #expect((100...800).contains(moved(city.0, city.1)), "\(city)") }
        let elsewhere = [
            (22.28, 114.16), (22.32, 114.17), (22.5, 114.13), (22.2, 113.55), (22.13, 113.56), (25.03, 121.56),
            (22.63, 120.3), (24.43, 118.32), (26.16, 119.95), (37.57, 126.98), (39.02, 125.75), (33.5, 126.53),
            (43.12, 131.89), (48.48, 135.08), (50.29, 127.54), (52.03, 113.5), (47.92, 106.92), (43.24, 76.95),
            (42.87, 74.59), (38.56, 68.79), (34.08, 74.8), (27.71, 85.32), (27.47, 89.64), (26.14, 91.74),
            (21.97, 96.08), (21.03, 105.85), (17.97, 102.63), (14.6, 120.98), (32.75, 129.88), (35.68, 139.69),
            (1.35, 103.82), (51.5, -0.1), (43.65, -79.38), (-33.87, 151.21), (0, 0)
        ]
        for city in elsewhere { #expect(moved(city.0, city.1) == 0, "\(city)") }
    }
}

extension DayTimeline {
    var trips: [Trip] { items.compactMap { if case .trip(let value) = $0 { value } else { nil } } }
    var stays: [Stay] { items.compactMap { if case .stay(let value) = $0 { value } else { nil } } }
    var gaps: [Gap] { items.compactMap { if case .gap(let value) = $0 { value } else { nil } } }
}

struct SimulatedDay {
    static let start = Date(timeIntervalSinceReferenceDate: 750_000_000)

    private enum Truth: Equatable {
        case still, moving(TravelMode), jammed
    }

    private struct Moment {
        let x: Double, y: Double, speed: Double, truth: Truth, delivered: Bool, closed: Bool, recording: UUID, jumped: Bool
    }

    struct Score {
        var correct = 0.0
        var confidentlyWrong = 0.0
        var walkingAsVehicle = 0.0
        var vehicleAsWalking = 0.0
    }

    private let motion: Bool
    /// Between tall buildings: errors of 20 to 50 m and a poor speed reading.
    var streetCanyon = false
    /// The motion chip takes every step for a car.
    var mistakesWalksForDrives = false
    private var random: SeededRandom
    private var moments: [Moment] = []
    private var x = 0.0
    private var y = 0.0
    private var heading = 0.6
    private var recording = UUID()
    private(set) var distances: [TravelMode: Double] = [:]

    init(motion: Bool, seed: UInt64) {
        self.motion = motion
        random = SeededRandom(state: seed)
    }

    /// Home, walk to the bus, bus with a jam, walk, office, lunch on foot, drive with a fuel stop, shop, drive home.
    static func mixed(motion: Bool, seed: UInt64) -> SimulatedDay {
        var day = SimulatedDay(motion: motion, seed: seed)
        day.stay(60)
        day.walk(9)
        day.stay(3)
        day.bus(14)
        day.jam(9)
        day.bus(12)
        day.walk(6)
        day.stay(150)
        day.walk(8)
        day.stay(40)
        day.walkBack(8)
        day.stay(120)
        day.drive(12, 14)
        day.stay(5)
        day.drive(14, 22)
        day.jam(7)
        day.drive(5, 11)
        day.stay(45)
        return day
    }

    mutating func stay(_ minutes: Double) {
        for _ in 0..<Int(minutes * 60) { step(0, .still) }
    }

    mutating func walk(_ minutes: Double) { move(.walking, minutes, 1.35) }

    /// The same way back, from the end of the last walk.
    mutating func walkBack(_ minutes: Double) {
        let path = moments.filter { $0.truth == .moving(.walking) }.suffix(Int(minutes * 60)).reversed()
        for point in path {
            (x, y) = (point.x, point.y)
            step(0, .moving(.walking), shown: point.speed)
        }
    }

    mutating func move(_ mode: TravelMode, _ minutes: Double, _ speed: Double) {
        for second in 0..<Int(minutes * 60) {
            // A crossing now and then.
            let waiting = mode != .vehicle && second % 240 > 222
            step(waiting ? 0 : speed * (1 + 0.1 * random.normal()), .moving(mode), turn: speed > 100 ? 0 : 0.01)
        }
    }

    /// Lights every minute or two, with braking and pulling away.
    mutating func drive(_ minutes: Double, _ cruise: Double) {
        var speed = 0.0
        let cycle = 95 + Int(random.unit() * 40)
        for second in 0..<Int(minutes * 60) {
            let target = second % cycle > cycle - 28 ? 0 : cruise
            speed += max(-2.5, min(1.6, target - speed))
            step(max(0, speed + 0.3 * random.normal()), .moving(.vehicle), turn: 0.004)
        }
    }

    mutating func bus(_ minutes: Double) {
        var speed = 0.0
        for second in 0..<Int(minutes * 60) {
            let target = second % 80 > 55 ? 0 : 10.0
            speed += max(-1.8, min(1.0, target - speed))
            step(max(0, speed), .moving(.vehicle), turn: 0.004)
        }
    }

    /// Standing, creeping at walking pace, then a short surge.
    mutating func jam(_ minutes: Double) {
        var speed = 0.0
        var target = 0.0
        for second in 0..<Int(minutes * 60) {
            if second % 12 == 0 {
                let draw = random.unit()
                target = draw < 0.45 ? 0 : draw < 0.8 ? 1.5 : 4.5
            }
            speed += max(-1.5, min(1, target - speed))
            step(max(0, speed), .jammed, turn: 0.002)
        }
    }

    /// The phone lies still while its fixes come from another place, and then from here again.
    mutating func jump(_ metres: Double, seconds: Int) {
        x += metres
        for _ in 0..<seconds { step(0, .still, jumped: true) }
        x -= metres
        for _ in 0..<30 { step(0, .still, jumped: true) }
    }

    /// The phone keeps moving but nothing is delivered.
    mutating func silence(_ minutes: Double, _ speed: Double) {
        for _ in 0..<Int(minutes * 60) { step(speed, .moving(.vehicle), delivered: false) }
    }

    mutating func closed(_ minutes: Double) {
        for _ in 0..<Int(minutes * 60) { step(0, .still, delivered: false, closed: true) }
    }

    mutating func newRecording() {
        recording = UUID()
        silence(1, 10)
    }

    private mutating func step(
        _ speed: Double, _ truth: Truth, turn: Double = 0, delivered: Bool = true, closed: Bool = false, shown: Double? = nil,
        jumped: Bool = false
    ) {
        heading += turn * random.normal()
        x += speed * sin(heading)
        y += speed * cos(heading)
        let speed = shown ?? speed
        switch truth {
        case .moving(let mode): distances[mode, default: 0] += speed
        case .jammed: distances[.vehicle, default: 0] += speed
        case .still: break
        }
        moments.append(Moment(x: x, y: y, speed: speed, truth: truth, delivered: delivered, closed: closed, recording: recording, jumped: jumped))
    }

    /// One fix a second with drifting error, quiet while still, and activity hints that arrive late and sometimes drop out.
    func samples() -> [CaptureSampleEnvelope] {
        var random = random
        var policy = TrackingPolicy(startedAt: Self.start, resuming: false)
        var active = moments.first?.recording
        var wasClosed = false
        var driftX = 0.0, driftY = 0.0
        var stillSince: Int?
        var hint: (movement: Movement, since: Int)?
        var pending: (movement: Movement, since: Int)?
        var saved: [CaptureSampleEnvelope] = []
        for (second, moment) in moments.enumerated() {
            let error = streetCanyon ? 4.0 : 1.2
            driftX = 0.97 * driftX + random.normal() * error
            driftY = 0.97 * driftY + random.normal() * error
            let time = Self.start.addingTimeInterval(Double(second))

            let real: Movement = switch moment.truth {
            case .still: .stationary
            case .jammed: .automotive
            case .moving(.walking) where mistakesWalksForDrives: .automotive
            case .moving(.walking): moment.speed > 0 ? .walking : .stationary
            case .moving(.running): .running
            case .moving(.cycling): .cycling
            case .moving: .automotive
            }
            if pending?.movement != real { pending = (real, second) }
            if let pending, second - pending.since >= 12, hint?.movement != pending.movement {
                hint = random.unit() < 0.1 ? (.unknown, second) : pending
            }

            if moment.speed < 0.2 { stillSince = stillSince ?? second } else { stillSince = nil }
            let resting = stillSince.map { second - $0 } ?? 0
            wasClosed = wasClosed || moment.closed
            // Core Location reports stationary, then goes quiet until the phone moves.
            guard moment.delivered, moment.jumped || resting < 200 || resting % 900 == 0 else { continue }
            if active != moment.recording {
                active = moment.recording
                policy = TrackingPolicy(startedAt: time, resuming: false)
            }
            if wasClosed { policy.resumed(); wasClosed = false }

            let accuracy = (streetCanyon ? 18 : 4) + abs(random.normal()) * (streetCanyon ? 12 : 3)
            let sample = RouteSample(
                recordingID: moment.recording, observedAt: time,
                latitude: (moment.y + driftY) / 111_195, longitude: (moment.x + driftX) / 111_195,
                horizontalAccuracy: accuracy,
                speed: max(0, moment.speed + (streetCanyon ? 0.9 : 0.25) * random.normal()), speedAccuracy: streetCanyon ? 2 : 0.5,
                isStationary: resting > 120 && !moment.jumped
            )
            let conditions = TrackingConditions(
                precise: true, background: true, lowPower: false, lowBattery: false, thermalPressure: false,
                motion: motion ? hint.map {
                    MotionHint(movement: $0.movement, confidence: .high, since: Self.start.addingTimeInterval(Double($0.since)))
                } : nil
            )
            guard case .save(let chosen) = policy.evaluate(sample, receivedAt: time, conditions: conditions) else { continue }
            policy.confirm(chosen)
            saved.append(CaptureSampleEnvelope(
                sample: chosen, epoch: CaptureEpoch(recordingID: moment.recording, revision: 1), sequence: Int64(saved.count + 1)
            ))
        }
        return saved
    }

    func timeline() -> DayTimeline {
        DayTimeline(
            samples: samples(), in: DateInterval(start: Self.start, duration: Double(moments.count)), isOpen: false
        )
    }

    /// Share of time with the right label. The first and last minute of each change of mode is not counted.
    func score(_ timeline: DayTimeline) -> Score {
        func label(_ truth: Truth) -> TravelMode? {
            switch truth {
            case .still: nil
            case .jammed: .vehicle
            case .moving(let mode): mode
            }
        }
        var counted = 0.0, correct = 0.0, wrong = 0.0
        var walking = 0.0, walkingAsVehicle = 0.0, vehicle = 0.0, vehicleAsWalking = 0.0
        for second in stride(from: 60, to: moments.count - 60, by: 5) {
            let truth = label(moments[second].truth)
            guard label(moments[second - 60].truth) == truth, label(moments[second + 60].truth) == truth else { continue }
            let time = Self.start.addingTimeInterval(Double(second))
            var found: TravelMode?
            var sure = false
            switch timeline.items.first(where: { $0.start <= time && time < $0.end }) {
            case .trip(let trip):
                found = trip.pauses.contains { $0.start <= time && time < $0.end } ? nil : trip.mode
                sure = trip.confidence == .high
            case .stay(let stay): sure = stay.confidence == .high
            case .gap, nil: found = .unknown
            }
            counted += 1
            if found == truth { correct += 1 } else if sure { wrong += 1 }
            if truth == .walking { walking += 1; if found == .vehicle { walkingAsVehicle += 1 } }
            if truth == .vehicle { vehicle += 1; if found == .walking { vehicleAsWalking += 1 } }
        }
        return Score(
            correct: correct / max(1, counted), confidentlyWrong: wrong / max(1, counted),
            walkingAsVehicle: walkingAsVehicle / max(1, walking), vehicleAsWalking: vehicleAsWalking / max(1, vehicle)
        )
    }
}

struct SeededRandom {
    var state: UInt64

    mutating func unit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((value ^ (value >> 31)) >> 11) / Double(1 << 53)
    }

    mutating func normal() -> Double {
        (-2 * log(max(unit(), 1e-12))).squareRoot() * cos(2 * .pi * unit())
    }
}
