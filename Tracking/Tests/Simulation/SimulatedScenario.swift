import Foundation
@testable import KeepsakeTracking

/// Ways a phone and its owner make life hard for a tracker.
enum SimulatedScenario: String, CaseIterable, Sendable {
    case ordinary, noMotionAccess, lowPower
    case swipedDocumented, swipedNoRelaunch, closedByIOS, crashDuringSave
    case restart, refreshOff, lowPowerStopsWakes, batteryDies
    case permissionLowered, approximateOnly, streamGoesSilent, streamFails
    case diskFull, clockMoves, unopenedForWeeks, stoppedByPerson, everything

    var days: Int {
        switch self {
        case .unopenedForWeeks: 21
        case .everything: 5
        default: 3
        }
    }

    var rules: SystemRules {
        var rules = SystemRules()
        rules.launchesAfterSwipe = self != .swipedNoRelaunch
        rules.lowPowerStopsWakes = self == .lowPowerStopsWakes
        return rules
    }

    typealias Script = [(at: Int, what: SimulatedPhone.Happening)]

    /// The same seed gives the same script. Things happen mostly while the person is out, because then they hurt.
    func script(_ random: inout SimulatedRandom, _ days: SimulatedDays) -> Script {
        let count = days.moments.count
        func out(_ random: inout SimulatedRandom) -> Int {
            guard !days.legs.isEmpty, random.chance(0.75) else { return random.whole(600...(count - 1)) }
            let leg = random.pick(days.legs)
            return max(600, random.whole(max(0, leg.start - 300)...leg.end - 1))
        }
        var script: Script = []
        func several(_ perDay: Double, _ random: inout SimulatedRandom, _ body: (Int, inout SimulatedRandom) -> Void) {
            for _ in 0..<max(1, Int((perDay * Double(count) / 86_400).rounded())) { body(out(&random), &random) }
        }
        // People look at the app now and then.
        func looks(_ perDay: Double, _ random: inout SimulatedRandom) {
            several(perDay, &random) { at, random in script.append((at, .open(seconds: random.whole(10...180)))) }
        }
        switch self {
        case .ordinary, .noMotionAccess: looks(2, &random)
        case .lowPower, .lowPowerStopsWakes:
            script.append((random.whole(60...20_000), .lowPower(true)))
            several(self == .lowPower ? 0.5 : 1, &random) { at, _ in script.append((at, .systemEnds)) }
        case .swipedDocumented, .swipedNoRelaunch:
            several(1, &random) { at, random in
                script.append((at, .swipeAway))
                if self == .swipedNoRelaunch { script.append((at + random.whole(1800...30_000), .open(seconds: 60))) }
            }
        case .closedByIOS: several(3, &random) { at, _ in script.append((at, .systemEnds)) }
        case .crashDuringSave: several(3, &random) { at, random in script.append((at, .crashDuringSave(afterCommit: random.chance(0.5)))) }
        case .restart, .batteryDies:
            several(0.5, &random) { at, random in
                if self == .batteryDies {
                    script.append((max(60, at - 5000), .battery(0.18)))
                    script.append((max(60, at - 2500), .lowPower(true)))
                }
                script.append((at, .dies))
                let on = at + (self == .restart ? random.whole(40...150) : random.whole(1200...12_000))
                script.append((on, .starts(unlockAfter: random.whole(5...7200), launchedBeforeUnlock: random.chance(0.5))))
                if self == .batteryDies {
                    script.append((on, .battery(0.3)))
                    script.append((on + 3000, .lowPower(false)))
                }
            }
        case .refreshOff:
            script.append((random.whole(60...20_000), .backgroundRefresh(false)))
            several(1, &random) { at, random in
                script.append((at, .systemEnds))
                script.append((at + random.whole(1800...20_000), .open(seconds: 60)))
            }
        case .permissionLowered:
            several(1, &random) { at, random in
                let back = at + random.whole(300...9000)
                if random.chance(0.4) {
                    script += [(at, .servicesOff(true)), (back, .servicesOff(false))]
                } else {
                    script += [(at, .permission(random.chance(0.7) ? .whileInUse : .denied)), (back, .permission(.always))]
                }
                // Changing a setting means leaving the app and coming back.
                script.append((back + random.whole(1...20), .open(seconds: 30)))
            }
        case .approximateOnly:
            several(1, &random) { at, random in
                let back = at + random.whole(300...9000)
                script += [(at, .precise(false)), (back, .precise(true)), (back + 5, .open(seconds: 30))]
            }
        case .streamGoesSilent:
            several(4, &random) { at, random in script.append((at, .streamSilent(stubborn: random.chance(0.7) ? 0 : random.whole(10...300)))) }
        case .streamFails:
            several(4, &random) { at, random in script.append((at, random.chance(0.6) ? .streamFails : .streamRefused(seconds: random.whole(5...600)))) }
        case .diskFull:
            several(1, &random) { at, random in script += [(at, .diskFull(true)), (at + random.whole(30...7200), .diskFull(false))] }
        case .clockMoves:
            several(1, &random) { at, random in
                script.append((at, .clock(random.chance(0.7) ? random.between(-40, 40) : random.pick([-3600, 3600, -600, 900]))))
            }
        case .unopenedForWeeks: several(1, &random) { at, _ in script.append((at, .systemEnds)) }
        case .stoppedByPerson: script.append((random.whole(count / 3...count * 2 / 3), .stop))
        case .everything:
            looks(1, &random)
            let parts: [Self] = [.lowPower, .swipedDocumented, .closedByIOS, .crashDuringSave, .restart, .batteryDies,
                                 .permissionLowered, .approximateOnly, .streamGoesSilent, .streamFails, .diskFull]
            for _ in 0..<random.whole(2...5) { script += random.pick(parts).script(&random, days) }
        }
        return script.filter { $0.at < count }
    }

    /// Plays one seed and scores it.
    @MainActor
    func run(seed: UInt64, start: Date, days length: Int? = nil, tracing: Bool = false, look: ((SimulatedPhone) -> Void)? = nil) throws -> SimulationScore {
        var random = SimulatedRandom(seed ^ 0x5CE)
        let days = SimulatedDays(seed: seed, days: length ?? self.days, homebody: random.chance(0.15))
        let script = script(&random, days)
        let phone = try SimulatedPhone(seed: seed, days: days, rules: rules, motionAllowed: self != .noMotionAccess, start: start)
        defer { phone.disk.remove() }
        phone.isTracing = tracing
        phone.play(script)
        look?(phone)
        return SimulationScore(phone, rows: phone.disk.rows(phone.time), seed: seed)
    }
}
