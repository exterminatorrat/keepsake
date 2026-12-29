import CoreLocation
import Foundation
@testable import KeepsakeTracking

/// Turns the true place into what a phone would report. Errors drift slowly and also jump about from second to
/// second, and the accuracy the phone claims is right about two times out of three, as Apple says it is.
struct SimulatedReceiver {
    struct Options {
        var lowPower = false
        var precise = true
        /// Seconds between fixes when the phone saves power. Apple publishes no number, so each run draws one.
        var lowPowerSpacing = 1
    }

    private var random: SimulatedRandom
    private var slow = (x: 0.0, y: 0.0)
    private var fast = (x: 0.0, y: 0.0)
    private var nextIndoors = 0
    private var blindUntil = -1
    private var wasBlind = false
    private var roughUntil = -1
    private var jump: (until: Int, x: Double, y: Double, honest: Bool)?
    private var approximate: (at: Int, place: TrackCoordinate)?
    private(set) var last: CLLocation?

    init(seed: UInt64) { random = SimulatedRandom(seed ^ 0x6E05) }

    static func location(
        _ place: TrackCoordinate, accuracy: Double, speed: Double = -1, speedAccuracy: Double = -1,
        course: Double = -1, courseAccuracy: Double = -1, at date: Date
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude),
            altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: -1, course: course,
            courseAccuracy: courseAccuracy, speed: speed, speedAccuracy: speedAccuracy, timestamp: date
        )
    }

    /// Whether satellites or Wi-Fi reach the phone here at all.
    static func hasSignal(_ place: Surroundings) -> Bool { place != .tunnel && place != .underground && place != .station }

    mutating func read(_ truth: TrueMoment, in days: SimulatedDays, second: Int, date: Date, options: Options) -> CLLocation? {
        guard options.precise else { return rough(truth, in: days, second: second, date: date) }
        let (slowSize, fastSize): (Double, Double) = switch truth.place {
        case .open: (2.6, 1.2)
        case .street: (4.4, 2)
        case .tall: (12, 5)
        case .indoors: (14, 6)
        case .tunnel, .underground, .station: (40, 10)
        }
        let memory = exp(-1 / (truth.isTravelling ? 90.0 : 500.0))
        let kick = (1 - memory * memory).squareRoot()
        slow.x = slow.x * memory + random.normal(0, slowSize) * kick
        slow.y = slow.y * memory + random.normal(0, slowSize) * kick
        fast.x = fast.x * 0.78 + random.normal(0, fastSize) * 0.63
        fast.y = fast.y * 0.78 + random.normal(0, fastSize) * 0.63

        if !Self.hasSignal(truth.place) {
            wasBlind = true
            // Platforms often have Wi-Fi, which places the phone roughly.
            guard truth.place == .station, random.chance(0.03) else { return nil }
            return fix(truth, days, error: (random.normal(0, 90), random.normal(0, 90)), accuracy: random.between(65, 400), date: date)
        }
        if wasBlind {
            wasBlind = false
            blindUntil = second + random.whole(1...30)
        }
        if second < blindUntil { return nil }
        if truth.place == .indoors {
            guard second >= nextIndoors else { return nil }
            nextIndoors = second + random.whole(3...12)
        } else if options.lowPower && second % options.lowPowerSpacing != 0 {
            return nil
        }
        if let last, random.chance(0.004) { return last }

        if second >= roughUntil, random.chance(1 / 5400) { roughUntil = second + random.whole(8...60) }
        if second < roughUntil {
            return fix(truth, days, error: (random.normal(0, 320), random.normal(0, 320)), accuracy: random.between(300, 1500), date: date)
        }
        if truth.place == .indoors, jump == nil, random.chance(1 / 900) {
            let size = random.between(60, 380), direction = random.between(0, 2 * .pi)
            jump = (second + random.whole(5...70), sin(direction) * size, cos(direction) * size, random.chance(0.6))
        }
        if let current = jump, second > current.until || truth.place != .indoors { jump = nil }
        let typical = (slowSize * slowSize + fastSize * fastSize).squareRoot() * 1.51 * (options.lowPower ? 1.2 : 1)
        var accuracy = max(3, random.skewed(median: typical, spread: 0.22))
        var error = (slow.x + fast.x, slow.y + fast.y)
        if let jump {
            error = (error.0 + jump.x, error.1 + jump.y)
            accuracy = jump.honest ? random.between(65, 250) : random.between(15, 45)
        }
        return fix(truth, days, error: error, accuracy: accuracy, date: date)
    }

    private mutating func fix(
        _ truth: TrueMoment, _ days: SimulatedDays, error: (Double, Double), accuracy: Double, date: Date
    ) -> CLLocation {
        let place = days.coordinate(Double(truth.x) + error.0, Double(truth.y) + error.1)
        var speed = -1.0, speedAccuracy = -1.0, course = -1.0, courseAccuracy = -1.0
        if truth.place != .indoors && accuracy < 65 && !random.chance(0.02) {
            let noise = truth.place == .tall ? 0.7 : 0.25
            speed = abs(Double(truth.speed) + random.normal(0, noise))
            speedAccuracy = noise * random.between(1, 1.8)
            if speed > 0.6 {
                courseAccuracy = min(180, noise / speed * 57 * random.between(1, 2))
                course = (Double(truth.course) + random.normal(0, courseAccuracy / 2)).truncatingRemainder(dividingBy: 360)
                if course < 0 { course += 360 }
            }
        } else if accuracy < 65 && random.chance(0.3) {
            speed = abs(random.normal(0, 0.35))
            speedAccuracy = random.between(0.4, 1.4)
        }
        let result = Self.location(
            place, accuracy: accuracy, speed: speed, speedAccuracy: speedAccuracy,
            course: course, courseAccuracy: courseAccuracy, at: date
        )
        last = result
        return result
    }

    /// Precise Location off: a circle kilometres wide that changes only a few times an hour.
    private mutating func rough(_ truth: TrueMoment, in days: SimulatedDays, second: Int, date: Date) -> CLLocation? {
        if approximate == nil || second - approximate!.at > 900 {
            let place = days.coordinate(Double(truth.x) + random.normal(0, 900), Double(truth.y) + random.normal(0, 900))
            approximate = (second, place)
            return Self.location(place, accuracy: random.between(1800, 6000), at: date)
        }
        return nil
    }

    /// The fix that comes with a wake from iOS. It rests on cell towers and Wi-Fi more than on satellites.
    mutating func coarse(_ truth: TrueMoment, in days: SimulatedDays, date: Date) -> CLLocation {
        let accuracy = min(1500, max(20, random.skewed(median: 120, spread: 0.9)))
        let size = accuracy / 1.51
        return Self.location(
            days.coordinate(Double(truth.x) + random.normal(0, size), Double(truth.y) + random.normal(0, size)),
            accuracy: accuracy, at: date
        )
    }
}
