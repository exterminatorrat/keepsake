import SwiftUI
import UIKit

/// Someone in the group's panel, as strip and list show them.
struct GroupRow: Identifiable {
    let person: Person
    let fact: PersonFact
    let line: DayLine?
    let ending: DayLine.Ending

    var id: Person.ID { person.id }
    /// "Nora, walking for 12 minutes, Kensington High Street, 1.2 kilometers away"
    var spoken: String {
        if person.sharing == .paused { return "\(person.name), sharing paused \(fact.spoken)" }
        return [person.name, fact.spoken, fact.place, fact.meters.map(Words.spokenAway)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// How much room everyone's words take, which decides how the rows are laid out.
@MainActor
struct RowSizes {
    let scale: CGFloat
    var isStacked = false
    var long: Set<Int> = []
    /// How wide each name is, and what the place has beside the words on the right.
    let names: [CGFloat]
    var columns: [CGFloat] = []

    init(_ rows: [GroupRow], scale: CGFloat, width: CGFloat) {
        self.scale = scale
        func measure(_ text: String, _ size: CGFloat, _ weight: CGFloat, _ tracking: CGFloat = 0) -> CGFloat {
            ceil((text as NSString).size(withAttributes: [.font: Inter.font(size * scale, weight)]).width + tracking * scale * CGFloat(text.count))
        }
        names = rows.map { measure($0.person.name, 17, 600, -0.2) }
        let all = GroupPlan(width: width, count: rows.count).textWidth
        let right = rows.map { max(measure($0.fact.distance ?? "", 15, 400), measure($0.fact.state, 13, $0.fact.isWarning ? 500 : 400)) }
        isStacked = scale > 1 && all - (right.max() ?? 0) - 12 < 190
        columns = right.map { isStacked || $0 == 0 ? all : all - $0 - 12 }
        for (index, row) in rows.enumerated() where measure(row.fact.place, 15, 400) > columns[index] { long.insert(index) }
    }
}

/// What a row says beside someone's face and under their name, which both come from the strip.
struct RowWords: View {
    let row: GroupRow
    let plan: GroupPlan
    /// How wide the place may be.
    let column: CGFloat
    /// It takes two lines.
    let isLong: Bool

    var body: some View {
        let fact = row.fact, line = plan.scale
        ZStack(alignment: .topLeading) {
            Text(fact.place).inter(15, 400, .second, line: 20, wraps: true).lineLimit(2)
                .frame(width: column, alignment: .leading)
                .offset(y: 22 * line)
            if let distance = fact.distance {
                Text(distance).inter(15, 400, line: 20).frame(width: plan.textWidth, alignment: .trailing)
                    .offset(y: plan.isStacked ? line : 2 * line)
            }
            if !fact.state.isEmpty {
                Text(fact.state).inter(13, fact.isWarning ? 500 : 400, fact.isWarning ? .warning : .second, line: 18)
                    .frame(width: plan.textWidth, alignment: plan.isStacked ? .leading : .trailing)
                    .offset(y: plan.isStacked ? (isLong ? 62 : 42) * line : 24 * line)
            }
        }
        .frame(width: plan.textWidth, height: plan.rowHeight, alignment: .topLeading)
        .padding(.leading, GroupPlan.textLeft)
        .frame(width: plan.width, alignment: .leading)
        .contentShape(.rect)
    }
}

/// Everyone's day under their words, from the same hour until now.
struct DayLines: View {
    let rows: [GroupRow]
    let plan: GroupPlan
    let hours: DayHours
    let now: Date
    let ride: PanelRide
    private static let height: CGFloat = 12

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if let line = row.line {
                    DayLineView(drawing: line.drawing(in: CGSize(width: plan.textWidth, height: Self.height), from: hours.start, now: now, ending: row.ending),
                                color: row.person.color.ink)
                        .frame(width: plan.textWidth, height: Self.height)
                        .modifier(place(index))
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: rows.map { $0.line != nil })
        .allowsHitTesting(false)
    }

    /// Comes along with its row, which has less room for it in the middle.
    private func place(_ index: Int) -> Riding {
        let full = plan.day(index)
        let middle = full - plan.row(index, .full) + plan.row(index, .middle)
        return Riding(ride: ride, low: CGPoint(x: GroupPlan.textLeft, y: middle), middle: CGPoint(x: GroupPlan.textLeft, y: middle),
                      full: CGPoint(x: GroupPlan.textLeft, y: full))
    }
}

/// A row stays where it is and dims under the finger, with the face and the name that lie over it.
struct RowPressStyle: ButtonStyle {
    let id: Person.ID
    let hand: GroupHand

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(Dimmed(id: id, hand: hand))
            .onChange(of: configuration.isPressed) { _, isPressed in hand.pressed = isPressed ? id : nil }
    }
}

struct Dimmed: ViewModifier {
    let id: Person.ID
    let hand: GroupHand

    func body(content: Content) -> some View {
        let isPressed = hand.pressed == id
        content.opacity(isPressed ? 0.6 : 1).animation(.easeOut(duration: 0.12), value: isPressed)
    }
}
