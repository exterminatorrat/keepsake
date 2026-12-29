import Foundation
@testable import KeepsakeTracking

// simulate list
// simulate [runs per scenario] [first seed] [scenario, or all] [notes or trace]
let arguments = CommandLine.arguments.dropFirst().map { $0 }
if arguments == ["list"] {
    for scenario in SimulatedScenario.allCases { print(scenario.rawValue) }
    exit(0)
}
let runs = arguments.first.flatMap { UInt64($0) } ?? 20
let firstSeed = arguments.dropFirst().first.flatMap { UInt64($0) } ?? 1
let only = arguments.dropFirst(2).first.flatMap { SimulatedScenario(rawValue: $0) }
let start = Date(timeIntervalSince1970: 1_750_032_000)
var failed = false

/// `simulate 1 [seed] [scenario] points [from second] [to second]` lists what was saved then beside the truth.
@MainActor
func listPoints(_ phone: SimulatedPhone) {
    guard arguments.count > 5, arguments[3] == "points", let from = Int(arguments[4]), let to = Int(arguments[5]) else { return }
    for row in phone.disk.rows(phone.time) {
        let second = Int(row.sample.observedAt.timeIntervalSince(phone.time.start))
        guard (from...to).contains(second) else { continue }
        let truth = phone.days.moments[second], evidence = row.sample.tracking
        let place = phone.days.coordinate(Double(truth.x), Double(truth.y))
        let off = place.distance(to: TrackCoordinate(latitude: row.sample.latitude, longitude: row.sample.longitude))
        print(second, "true", truth.movement, truth.speed, truth.place, "x", Int(truth.x), "y", Int(truth.y), "| off", Int(off), "±", Int(row.sample.horizontalAccuracy),
              "speed", row.sample.speed.map { ($0 * 10).rounded() / 10 } ?? -1, "±", row.sample.speedAccuracy.map { ($0 * 10).rounded() / 10 } ?? -1,
              evidence?.movement ?? .unknown, evidence?.confidence ?? .low, evidence?.motionAssisted == true ? "chip" : "", evidence?.breakBefore.map { "\($0)" } ?? "")
    }
}

for scenario in only.map({ [$0] }) ?? SimulatedScenario.allCases {
    var total = SimulationScore()
    for seed in firstSeed..<(firstSeed + runs) { total.add(try scenario.run(seed: seed, start: start, tracing: arguments.last == "trace", look: listPoints)) }
    let misses = total.misses
    print("\(misses.isEmpty ? "PASS" : "FAIL") \(scenario.rawValue)\n\(total.summary)")
    let mixups = total.confused.sorted { $0.value > $1.value }.prefix(5).map { "\($0.key) \($0.value) min" }
    print("    mix-ups of \(total.minutes) min: \(mixups.joined(separator: ", "))")
    if arguments.count > 3 { for note in total.notes { print("    \(note)") } }
    for miss in misses { print("    MISSED \(miss)") }
    if !misses.isEmpty { failed = true }
}
exit(failed ? 1 : 0)
