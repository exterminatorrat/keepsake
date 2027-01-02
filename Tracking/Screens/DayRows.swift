import SwiftUI

/// Every part of someone's day, the newest first: when, the line of the day, where or how, and how long.
/// The same columns in a person's panel and in their day, so the line stays where it is when one becomes the other.
struct DayRows: View {
    let list: DayList
    let color: PersonColor
    let scale: CGFloat
    /// The leg that is on the map.
    var chosen: Int?
    /// Nil where a row leads nowhere.
    var choose: ((DayList.Row) -> Void)?

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(list.rows) { row in
                if let choose {
                    Button { choose(row) } label: { DayRow(row: row, list: list, color: color, scale: scale) }
                        .buttonStyle(PressStyle())
                        .background(row.leg == chosen ? color.sky : .clear)
                        .accessibilityLabel(row.spoken)
                        .accessibilityAddTraits(row.leg == chosen ? .isSelected : [])
                        .accessibilityHint("Shows it on the map")
                        .accessibilityIdentifier("leg-\(row.leg)")
                } else {
                    DayRow(row: row, list: list, color: color, scale: scale)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(row.spoken)
                }
            }
        }
    }

    /// From this size on the time stands over the name, where it has the whole width.
    nonisolated static func isStacked(_ scale: CGFloat) -> Bool { scale >= 1.2 }
}

private struct DayRow: View {
    let row: DayList.Row
    let list: DayList
    let color: PersonColor
    let scale: CGFloat

    private var isStop: Bool { row.sort == .visit }
    private var tone: Color { isStop ? .ink : .second }

    var body: some View {
        Group { if DayRows.isStacked(scale) { stacked } else { beside } }
            .contentShape(.rect)
    }

    private var beside: some View {
        HStack(spacing: 12) {
            name.lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            Text(row.length).inter(15, 400, tone, line: 20).fixedSize()
        }
        .padding(.leading, 108)
        .padding(.trailing, ScenePlan.margin)
        .frame(height: isStop ? 60 : 52)
        .background(alignment: .leading) {
            VStack(alignment: .leading, spacing: -1) {
                if let word { Text(word).inter(13, 400, .second, line: 18) }
                Text(clock.0).inter(15, 400, tone, line: 20)
                if word == nil, let half = clock.1 { Text(half).inter(13, 400, .second, line: 18) }
            }
            .fixedSize()
            .padding(.leading, ScenePlan.margin)
        }
        .background { Rail(row: row, list: list, color: color, x: 84) }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text([word, row.times == .allDay ? nil : [clock.0, clock.1].compactMap { $0 }.joined(separator: "\u{A0}")].compactMap { $0 }.joined(separator: " "))
                .inter(15, 400, .second, line: 20)
            name.lineLimit(3)
            Text(row.length).inter(15, 400, .second, line: 20)
        }
        .padding(.leading, 52)
        .padding(.trailing, ScenePlan.margin)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { Rail(row: row, list: list, color: color, x: 28, ring: 8 + 31 * min(1.3, scale)) }
    }

    @ViewBuilder private var name: some View {
        let isStacked = DayRows.isStacked(scale)
        switch row.sort {
        case .visit: Text(row.place?.name ?? row.title).inter(17, 600, line: 22, wraps: isStacked)
        case .journey: Text([row.title, row.distance].compactMap { $0 }.joined(separator: ", ")).inter(15, 400, isStacked ? .ink : .second, line: 20, wraps: isStacked)
        case .missing: Text("No location until \(list.clock(row.end))").inter(15, 400, isStacked ? .ink : .second, line: 20, wraps: isStacked)
        }
    }

    /// What stands over the time at both ends of a day.
    private var word: String? {
        switch row.times {
        case .since: list.span.isFinished ? nil : "Since"
        case .until: "Until"
        case .allDay: isBeside ? nil : "All day"
        case .between: nil
        }
    }

    private var isBeside: Bool { !DayRows.isStacked(scale) }

    /// The time, and the half of the day on its own line where hours go to twelve.
    private var clock: (String, String?) {
        if row.times == .allDay { return ("All day", nil) }
        let parts = list.clock(row.times == .until ? row.end : row.start).split(separator: "\u{A0}").map(String.init)
        return (parts[0], parts.dropFirst().first)
    }
}

/// The day's line, upright beside the list.
private struct Rail: View {
    let row: DayList.Row
    let list: DayList
    let color: PersonColor
    let x: CGFloat
    /// How far down the ring is. Nil is the middle.
    var ring: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height, ring = ring ?? height / 2
            switch row.sort {
            case .visit:
                Path { $0.addLines([CGPoint(x: x, y: row.leg == list.rows.count - 1 ? ring : 0), CGPoint(x: x, y: row.leg == 0 ? ring : height)]) }
                    .stroke(color.ink, lineWidth: 2.5)
                Circle().fill(row.isCurrent ? color.ink : .white).stroke(color.ink, lineWidth: 2.5).frame(width: 11, height: 11).position(x: x, y: ring)
            case .journey:
                let pen = DayPen.full(row.way), free = pen.dash == nil ? 2 + pen.width / 2 : 6
                Path { $0.addLines([CGPoint(x: x, y: free), CGPoint(x: x, y: height - free)]) }
                    .stroke(color.ink, style: pen.upright(over: height - 2 * free))
            // Nobody knows anything here, and the line says so too.
            case .missing: Color.clear
            }
        }
        .accessibilityHidden(true)
    }
}
