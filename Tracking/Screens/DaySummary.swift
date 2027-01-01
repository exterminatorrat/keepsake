import Foundation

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
}

private extension DaySummary.Total {
    mutating func add(meters: Double, seconds: TimeInterval) {
        self.meters += meters
        self.seconds += seconds
        count += 1
    }
}
