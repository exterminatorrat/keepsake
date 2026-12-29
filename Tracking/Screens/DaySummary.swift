import SwiftUI

/// A day in a few lines: how far and how long by each way of moving, and what is missing.
struct DaySummary: Equatable, Sendable {
    struct Total: Equatable, Identifiable, Sendable {
        let movement: Movement
        var meters: Double
        var seconds: TimeInterval
        var count: Int

        var id: Movement { movement }
    }

    /// Longest distance first.
    let totals: [Total]
    let stops: Int
    let missing: TimeInterval

    init(_ journal: DayJournal) {
        var totals: [Movement: Total] = [:]
        var missing: TimeInterval = 0
        for entry in journal.entries {
            switch entry.kind {
            case .journey(let journey):
                totals[journey.movement, default: Total(movement: journey.movement, meters: 0, seconds: 0, count: 0)]
                    .add(meters: journey.meters, seconds: entry.duration)
            case .gap: missing += entry.duration
            case .stop: break
            }
        }
        self.totals = totals.values.sorted {
            $0.meters == $1.meters ? $0.movement.rawValue < $1.movement.rawValue : $0.meters > $1.meters
        }
        self.missing = missing
        stops = journal.stops.count
    }

    /// One line for the first screen: "1.3 km by car · 900 m on foot · 3 stops".
    var line: String {
        var parts = totals.filter { $0.meters >= 50 }.prefix(2).map { "\(Words.distance($0.meters)) \($0.movement.way)" }
        if stops > 0 { parts.append(stops == 1 ? "1 stop" : "\(stops) stops") }
        return parts.isEmpty ? "Not enough points for a route yet" : parts.joined(separator: " · ")
    }
}

private extension DaySummary.Total {
    mutating func add(meters: Double, seconds: TimeInterval) {
        self.meters += meters
        self.seconds += seconds
        count += 1
    }
}

struct DaySummaryView: View {
    let summary: DaySummary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(summary.totals) { total in
                row(symbol: total.movement.symbol, color: total.movement.color,
                    title: total.movement.journeyTitle, trips: total.count,
                    value: "\(Words.distance(total.meters)) · \(Words.duration(total.seconds))")
            }
            if summary.missing > 0 {
                row(symbol: "location.slash", color: KeepsakeColor.secondary, title: "Not recorded", trips: 1,
                    value: Words.duration(summary.missing))
            }
        }
        .padding(16)
        .background(KeepsakeColor.badge, in: .rect(cornerRadius: 16))
    }

    private func row(symbol: String, color: Color, title: String, trips: Int, value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { label(symbol, color, title, trips); Spacer(); amount(value) }
            VStack(alignment: .leading, spacing: 4) { label(symbol, color, title, trips); amount(value) }
        }
        .accessibilityElement(children: .combine)
    }

    private func label(_ symbol: String, _ color: Color, _ title: String, _ trips: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 24).accessibilityHidden(true)
            Text(trips > 1 ? "\(title) × \(trips)" : title).foregroundStyle(KeepsakeColor.ink)
        }
        .font(.subheadline.weight(.semibold))
    }

    private func amount(_ value: String) -> some View {
        Text(value).font(.subheadline).monospacedDigit().foregroundStyle(KeepsakeColor.secondary)
    }
}

extension Movement {
    var way: String {
        switch self {
        case .unknown, .stationary: "moving"
        case .walking: "on foot"
        case .running: "running"
        case .cycling: "by bike"
        case .automotive: "by car"
        }
    }

    /// The map lines and the summary share these, and the lines also differ in pattern.
    var color: Color {
        switch self {
        case .automotive: KeepsakeColor.drive
        case .cycling: KeepsakeColor.cycle
        default: KeepsakeColor.accent
        }
    }
}
