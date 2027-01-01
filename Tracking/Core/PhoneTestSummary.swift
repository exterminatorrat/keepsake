#if DEBUG
import Foundation

/// What happened to the app during a day in someone's pocket. Debug builds only. The file holds real places,
/// so it stays on the phone until the person shares it.
struct PhoneTestEntry: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case launch, wake, point, state, power, refresh, screen, mark
    }

    var at: Date
    var kind: Kind
    var text = ""
    /// 0 to 1, or nothing when iOS doesn't say.
    var battery: Double?
    var charging = false
    var lowPower = false
    var background = false
    var latitude: Double?
    var longitude: Double?
    var accuracy: Double?
    var moving: Bool?
}

/// The day in a few answers, without a single place in it.
struct PhoneTestSummary: Sendable {
    struct Return: Equatable, Sendable {
        let mark: String
        let at: Date
        /// Seconds until iOS started the app again on its own, and until a point was saved.
        var relaunch: TimeInterval?
        var point: TimeInterval?
        var openedByHand = false
    }

    static let gap: TimeInterval = 120
    static let closing = "Swiped away"
    static let opened = "Opened"

    private(set) var from: Date?
    private(set) var to: Date?
    private(set) var points = 0
    private(set) var backgroundPoints = 0
    private(set) var lowPowerPoints = 0
    private(set) var launches: [String: Int] = [:]
    private(set) var wakes: [String: Int] = [:]
    /// Time between points while the phone was moving, longest first.
    private(set) var gaps: [(at: Date, seconds: TimeInterval, lowPower: Bool)] = []
    private(set) var returns: [Return] = []
    /// What was noted by hand, with the age of the newest saved point at that moment.
    private(set) var notes: [(at: Date, text: String, age: TimeInterval?)] = []
    private(set) var batteryUsed = 0.0
    private(set) var unpluggedHours = 0.0

    init(_ entries: [PhoneTestEntry]) {
        let entries = entries.sorted { $0.at < $1.at }
        from = entries.first?.at
        to = entries.last?.at
        var last: PhoneTestEntry?
        var level: PhoneTestEntry?
        for (index, entry) in entries.enumerated() {
            if let battery = entry.battery {
                if let level, let before = level.battery, !level.charging, !entry.charging {
                    batteryUsed += max(0, before - battery)
                    unpluggedHours += entry.at.timeIntervalSince(level.at) / 3600
                }
                level = entry
            }
            switch entry.kind {
            case .launch:
                // At launch iOS doesn't say yet whether a screen follows.
                let byHand = entries[index...].prefix { $0.at.timeIntervalSince(entry.at) <= 10 }
                    .contains { $0.kind == .screen && $0.text == Self.opened }
                launches[byHand ? "by hand" : "by iOS", default: 0] += 1
                guard let index = returns.indices.last, returns[index].relaunch == nil, !returns[index].openedByHand else { continue }
                if byHand { returns[index].openedByHand = true }
                else { returns[index].relaunch = entry.at.timeIntervalSince(returns[index].at) }
            case .wake: wakes[entry.text, default: 0] += 1
            case .mark:
                if entry.text == Self.closing { returns.append(Return(mark: entry.text, at: entry.at)) }
                else { notes.append((entry.at, entry.text, last.map { entry.at.timeIntervalSince($0.at) })) }
            case .point:
                points += 1
                if entry.background { backgroundPoints += 1 }
                if entry.lowPower { lowPowerPoints += 1 }
                if let last, last.moving == true || entry.moving == true {
                    let seconds = entry.at.timeIntervalSince(last.at)
                    if seconds > Self.gap { gaps.append((last.at, seconds, last.lowPower || entry.lowPower)) }
                }
                last = entry
                // Points in the first seconds belong to the app that is about to be closed.
                if let index = returns.indices.last, returns[index].point == nil,
                   returns[index].relaunch != nil || returns[index].openedByHand {
                    returns[index].point = entry.at.timeIntervalSince(returns[index].at)
                }
            case .state, .power, .refresh, .screen: break
            }
        }
        gaps.sort { $0.seconds > $1.seconds }
    }

    var text: String {
        func time(_ date: Date?) -> String { date?.formatted(date: .abbreviated, time: .shortened) ?? "–" }
        func span(_ seconds: TimeInterval) -> String {
            seconds < 90 ? "\(Int(seconds)) s" : "\(Int((seconds / 60).rounded())) min"
        }
        func counts(_ values: [String: Int]) -> String {
            values.isEmpty ? "none" : values.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        }
        var lines = [
            "Keepsake phone test, \(time(from)) to \(time(to))",
            "Points saved: \(points), in the background: \(backgroundPoints), in Low Power Mode: \(lowPowerPoints)",
            "App starts: \(counts(launches))",
            "Wake-ups by iOS: \(counts(wakes))",
        ]
        if unpluggedHours >= 0.5 {
            lines.append(String(format: "Phone battery used while unplugged: %.0f%% in %.1f h, by everything on the phone", batteryUsed * 100, unpluggedHours))
        }
        for item in returns {
            let outcome = if let relaunch = item.relaunch {
                "iOS started it again after \(span(relaunch))" + (item.point.map { ", next point after \(span($0))" } ?? ", no point yet")
            } else if item.openedByHand { "it stayed closed until it was opened by hand" } else { "it has not started again" }
            lines.append("\(item.mark) at \(time(item.at)): \(outcome)")
        }
        for note in notes {
            lines.append("\(note.text) at \(time(note.at)): newest saved point " + (note.age.map { "\(span($0)) old" } ?? "none yet"))
        }
        lines.append(gaps.isEmpty ? "No gap over 2 minutes next to movement" : "Gaps over 2 minutes next to movement: \(gaps.count)")
        for gap in gaps.prefix(10) {
            lines.append("  \(time(gap.at)): \(span(gap.seconds))" + (gap.lowPower ? ", Low Power Mode" : ""))
        }
        return lines.joined(separator: "\n")
    }
}
#endif
