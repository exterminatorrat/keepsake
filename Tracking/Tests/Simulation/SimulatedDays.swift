import Foundation
@testable import KeepsakeTracking

enum Surroundings: UInt8 { case open, street, tall, indoors, tunnel, underground, station }

/// Where the person really is, one entry a second, in metres from a made-up centre.
struct TrueMoment {
    var x: Float = 0
    var y: Float = 0
    var speed: Float = 0
    var course: Float = 0
    var movement = Movement.stationary
    var place = Surroundings.indoors
    /// Pacing about a home or an office. The person moves, but goes nowhere.
    var pottering = false

    var isTravelling: Bool { movement != .stationary }
}

/// Made-up days. Speeds, stops and waits follow published numbers for city traffic, buses, metros and walking.
struct SimulatedDays {
    enum Kind: CaseIterable { case walk, run, cycle, drive, bus, metro, train }

    private(set) var moments: [TrueMoment] = []
    private(set) var legs: [(kind: Kind, start: Int, end: Int)] = []
    let latitude: Double
    let longitude: Double
    private var random: SimulatedRandom
    private var x = 0.0
    private var y = 0.0
    private var heading = 0.0

    init(seed: UInt64, days: Int, homebody: Bool = false) {
        random = SimulatedRandom(seed ^ 0xDA15)
        latitude = random.between(-52, 60)
        longitude = random.between(-179, 179)
        moments.reserveCapacity(days * 86_400)
        for day in 0..<days { live(day, homebody: homebody) }
        moments.removeLast(max(0, moments.count - days * 86_400))
        let count = moments.count
        legs = legs.filter { $0.start < count }.map { ($0.kind, $0.start, min($0.end, count)) }
    }

    func coordinate(_ x: Double, _ y: Double) -> TrackCoordinate {
        let metres = 111_195.08
        var east = longitude + x / (metres * cos(latitude * .pi / 180))
        if east > 180 { east -= 360 } else if east < -180 { east += 360 }
        return TrackCoordinate(latitude: latitude + y / metres, longitude: east)
    }

    // MARK: A day

    private mutating func live(_ day: Int, homebody: Bool) {
        let midnight = day * 86_400
        let end = midnight + 86_400
        stay(until: midnight + Int(random.normal(7.3, 0.8) * 3600), asleep: true)
        if homebody && random.chance(0.6) {
            stay(until: end, asleep: false)
            return
        }
        let home = (x, y)
        let commute = random.pick([Kind.drive, .drive, .drive, .bus, .metro, .train, .cycle, .walk])
        let away = travel(commute, to: nil)
        stay(for: random.between(1.5, 4) * 3600)
        if random.chance(0.6) {
            let lunch = (x, y)
            _ = travel(.walk, to: nil, scale: 0.4)
            stay(for: random.between(900, 3000))
            _ = travel(.walk, to: lunch)
        }
        stay(for: random.between(1, 4) * 3600)
        if random.chance(0.4) {
            _ = travel(random.pick([.drive, .walk, .bus]), to: nil, scale: 0.6)
            stay(for: random.between(300, 4000))
        }
        _ = travel(away, to: home)
        if random.chance(0.35), moments.count < midnight + 21 * 3600 {
            stay(for: random.between(1200, 5000))
            _ = travel(random.pick([.run, .walk, .cycle, .drive]), to: nil, scale: 0.5)
            if random.chance(0.6) { stay(for: random.between(200, 5000)) }
            _ = travel(random.pick([.walk, .drive]), to: home)
        }
        stay(until: min(end - 1, max(moments.count, midnight + Int(random.normal(23, 0.7) * 3600))), asleep: false)
        stay(until: end, asleep: true)
    }

    private mutating func travel(_ kind: Kind, to target: (Double, Double)?, scale: Double = 1) -> Kind {
        let far: ClosedRange<Double> = switch kind {
        case .walk: 400...2200
        case .run: 2500...8000
        case .cycle: 1500...9000
        case .drive: 2500...28_000
        case .bus: 1800...9000
        case .metro: 3000...16_000
        case .train: 12_000...45_000
        }
        let goal = target ?? {
            let direction = random.between(0, 2 * .pi), length = random.between(far.lowerBound, far.upperBound) * scale
            return (x + sin(direction) * length, y + cos(direction) * length)
        }()
        // Anything but a walk starts and ends with one: to the car, the stop or the platform.
        let distance = hypot(goal.0 - x, goal.1 - y)
        guard kind != .walk, distance > 900 else {
            walk(to: goal)
            return kind
        }
        guard kind != .run else {
            record(.run) { $0.pace(to: goal, speed: $0.random.normal(2.9, 0.25), as: .running, stops: 0.15) }
            return kind
        }
        let approach = kind == .drive || kind == .cycle ? random.between(20, 150) : random.between(120, 700)
        let share = min(0.3, approach / distance)
        walk(to: (x + (goal.0 - x) * share, y + (goal.1 - y) * share))
        let last = min(0.3, approach / distance)
        let out = (goal.0 + (x - goal.0) * last, goal.1 + (y - goal.1) * last)
        switch kind {
        case .cycle: record(.cycle) { $0.pace(to: out, speed: $0.random.normal(5.1, 0.7), as: .cycling, stops: 0.35) }
        case .drive:
            hold(Int(random.between(15, 120)), .automotive, random.chance(0.3) ? .indoors : .street)
            record(.drive) { $0.drive(to: out, isBus: false) }
        case .bus:
            hold(Int(random.waiting(mean: 240)), .stationary, .street)
            record(.bus) { $0.drive(to: out, isBus: true) }
        case .metro:
            hold(Int(random.between(40, 300)), .stationary, .station)
            record(.metro) { $0.rail(to: out, top: $0.random.between(18, 22), spacing: 1100, under: true) }
        case .train:
            hold(Int(random.between(60, 600)), .stationary, .open)
            record(.train) { $0.rail(to: out, top: $0.random.between(28, 45), spacing: 6500, under: false) }
        default: break
        }
        walk(to: goal)
        return kind
    }

    private mutating func record(_ kind: Kind, _ body: (inout Self) -> Void) {
        let start = moments.count
        body(&self)
        legs.append((kind, start, moments.count))
    }

    private mutating func walk(to goal: (Double, Double)) {
        record(.walk) { $0.pace(to: goal, speed: $0.random.normal(1.36, 0.17), as: .walking, stops: 0.4) }
    }

    // MARK: Stays

    private mutating func stay(for seconds: Double) { stay(until: moments.count + Int(seconds), asleep: false) }

    /// The phone lies on a table most of the time. Now and then someone carries it through the building.
    private mutating func stay(until end: Int, asleep: Bool) {
        let centre = (x, y)
        while moments.count < end {
            let quiet = Int(random.waiting(mean: asleep ? 14_000 : 1500)) + 60
            hold(min(quiet, end - moments.count), .stationary, .indoors)
            guard moments.count < end else { break }
            let spot = (centre.0 + random.normal(0, 9), centre.1 + random.normal(0, 9))
            let steps = max(1, Int(hypot(spot.0 - x, spot.1 - y) / 0.8))
            let step = ((spot.0 - x) / Double(steps), (spot.1 - y) / Double(steps))
            for _ in 0..<min(steps, end - moments.count) {
                x += step.0
                y += step.1
                add(0.8, atan2(step.0, step.1), .stationary, .indoors, pottering: true)
            }
        }
        (x, y) = centre
    }

    private mutating func hold(_ seconds: Int, _ movement: Movement, _ place: Surroundings) {
        for _ in 0..<max(0, seconds) { add(0, heading, movement, place) }
    }

    private mutating func add(_ speed: Double, _ course: Double, _ movement: Movement, _ place: Surroundings, pottering: Bool = false) {
        var degrees = course * 180 / .pi
        if degrees < 0 { degrees += 360 }
        moments.append(TrueMoment(
            x: Float(x), y: Float(y), speed: Float(speed), course: Float(degrees), movement: movement, place: place, pottering: pottering
        ))
    }

    // MARK: Moving

    /// Streets run in a grid, so people turn corners instead of walking through buildings.
    private mutating func corners(to goal: (Double, Double), block: ClosedRange<Double>) -> [(Double, Double)] {
        let turn = random.between(0, .pi / 2)
        var at = (x, y), points: [(Double, Double)] = []
        var u = (goal.0 - x) * cos(turn) + (goal.1 - y) * sin(turn)
        var v = -(goal.0 - x) * sin(turn) + (goal.1 - y) * cos(turn)
        while abs(u) > 1 || abs(v) > 1 {
            let alongU = abs(v) <= 1 || (abs(u) > 1 && random.chance(abs(u) / (abs(u) + abs(v))))
            let length = min(random.between(block.lowerBound, block.upperBound), alongU ? abs(u) : abs(v))
            if alongU {
                let move = u < 0 ? -length : length
                at = (at.0 + move * cos(turn), at.1 + move * sin(turn))
                u -= move
            } else {
                let move = v < 0 ? -length : length
                at = (at.0 - move * sin(turn), at.1 + move * cos(turn))
                v -= move
            }
            points.append(at)
        }
        points.append(goal)
        return points
    }

    private mutating func pace(to goal: (Double, Double), speed: Double, as movement: Movement, stops: Double) {
        let tall = random.chance(0.25)
        let usual = max(0.7, speed)
        for corner in corners(to: goal, block: 70...220) {
            var left = hypot(corner.0 - x, corner.1 - y)
            guard left > 0.5 else { continue }
            heading = atan2(corner.0 - x, corner.1 - y)
            while left > 0.5 {
                let now = min(left, max(0.5, usual + random.normal(0, usual * 0.08)))
                x += sin(heading) * now
                y += cos(heading) * now
                left -= now
                add(now, heading, movement, tall ? .tall : .street)
            }
            if random.chance(stops) { hold(Int(random.between(4, 48)), movement, tall ? .tall : .street) }
        }
    }

    /// Lights, queues, crawling traffic, fast roads and tunnels. A bus also halts at its stops.
    private mutating func drive(to goal: (Double, Double), isBus: Bool) {
        let total = hypot(goal.0 - x, goal.1 - y)
        let fastRoad = !isBus && total > 9000 && random.chance(0.75)
        let tallFrom = random.chance(0.3) ? random.between(0, 0.8) : 2
        let tunnelAt = random.chance(isBus ? 0.05 : 0.2) ? random.between(0.2, 0.8) : 2
        let jamAt = random.chance(0.3) ? random.between(0.1, 0.8) : 2
        let tunnelLength = random.between(200, 2600), jamLength = random.between(200, 1800)
        let acceleration = random.between(1, 2.3)
        var speed = 0.0, done = 0.0, sinceStop = 0.0, sinceLight = 0.0, limit = 12.0
        var nextStop = random.between(150, 480), nextLight = random.waiting(mean: 420)
        let points = corners(to: goal, block: fastRoad ? 900...4500 : 160...900)
        for (index, corner) in points.enumerated() {
            var left = hypot(corner.0 - x, corner.1 - y)
            guard left > 1 else { continue }
            let course = atan2(corner.0 - x, corner.1 - y)
            limit = fastRoad && index > 0 && index < points.count - 1 ? random.between(22, 33)
                : random.between(8.5, isBus ? 12.5 : 17)
            while left > 1 {
                let progress = done / max(1, total * 1.25)
                let inTunnel = progress > tunnelAt && done < tunnelAt * total * 1.25 + tunnelLength
                let inJam = progress > jamAt && done < jamAt * total * 1.25 + jamLength
                let place: Surroundings = inTunnel ? .tunnel : progress > tallFrom && progress < tallFrom + 0.25 ? .tall
                    : fastRoad ? .open : .street
                var wanted = limit
                if inJam { wanted = max(0, 2.6 + 2.6 * sin(Double(moments.count) / 17) + random.normal(0, 0.4)) }
                wanted = min(wanted, max(4.5, (2 * 1.8 * left).squareRoot()))
                speed += max(-3, min(acceleration, wanted - speed)) * 1
                speed = max(0, speed)
                heading += max(-0.5, min(0.5, atan2(sin(course - heading), cos(course - heading))))
                let step = min(left, speed)
                x += sin(course) * step
                y += cos(course) * step
                left -= step
                done += step
                sinceStop += step
                sinceLight += step
                add(speed, heading, .automotive, place)
                if isBus && sinceStop > nextStop {
                    brake(&speed, toward: course, left: &left, done: &done, place)
                    hold(Int(max(4, random.normal(12.4, 9.2))), .automotive, place)
                    sinceStop = 0
                    nextStop = random.between(150, 480)
                } else if !fastRoad || index == 0, sinceLight > nextLight, !inTunnel {
                    brake(&speed, toward: course, left: &left, done: &done, place)
                    hold(Int(random.between(3, 75)), .automotive, place)
                    sinceLight = 0
                    nextLight = random.waiting(mean: 480) + 60
                }
            }
        }
        hold(Int(random.between(5, 60)), .automotive, .street)
    }

    private mutating func brake(_ speed: inout Double, toward course: Double, left: inout Double, done: inout Double, _ place: Surroundings) {
        while speed > 0.3 {
            speed = max(0, speed - 2)
            let step = min(left, speed)
            x += sin(course) * step
            y += cos(course) * step
            left -= step
            done += step
            add(speed, course, .automotive, place)
        }
        speed = 0
    }

    private mutating func rail(to goal: (Double, Double), top: Double, spacing: Double, under: Bool) {
        let total = hypot(goal.0 - x, goal.1 - y)
        let stations = max(1, Int((total / spacing).rounded()))
        let from = (x, y)
        for station in 1...stations {
            let share = Double(station) / Double(stations)
            let bend = station == stations ? 0 : random.normal(0, spacing * 0.12)
            let next = (from.0 + (goal.0 - from.0) * share + bend, from.1 + (goal.1 - from.1) * share - bend)
            var left = hypot(next.0 - x, next.1 - y), speed = 0.0
            heading = atan2(next.0 - x, next.1 - y)
            while left > 1 {
                speed = min(speed + random.between(0.8, 1.2), top, max(1.5, (2 * 1.0 * left).squareRoot()))
                let step = min(left, speed)
                x += sin(heading) * step
                y += cos(heading) * step
                left -= step
                add(speed, heading, .automotive, under ? .underground : .open)
            }
            hold(Int(random.between(23, 64)), .automotive, under ? .station : .open)
        }
    }
}
