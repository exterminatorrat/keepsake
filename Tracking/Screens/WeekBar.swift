import SwiftUI

/// The seven days around the one that is open, in the same white bar as the tabs.
struct WeekBar: View {
    let days: DaysOpen
    /// The day that is open.
    let date: Date
    let color: Color
    /// Whose days they are.
    let name: String
    /// The calendar takes the place of the day, and no day is open then.
    var isOlder = false
    /// Nil where there is nothing older to open.
    var older: (() -> Void)?
    let choose: (Date) -> Void

    @Namespace private var space

    var body: some View {
        let week = days.week(showing: date)
        HStack(spacing: 0) {
            if let older {
                Button(action: older) {
                    VStack(spacing: 0) {
                        Icon("calendar", 26, isOlder ? .teal : .second).padding(.top, 12)
                        Text("Older").font(Font(Inter.font(11, isOlder ? 600 : 400))).foregroundStyle(isOlder ? Color.teal : .second).frame(height: 14).padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: 57, alignment: .top)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Older days, calendar")
                .accessibilityAddTraits(isOlder ? .isSelected : [])
                .accessibilityIdentifier("older")
            }
            ForEach(week, id: \.self) { day in cell(day) }
        }
        .padding(.horizontal, 9)
    }

    private func cell(_ day: Date) -> some View {
        let isOpen = days.isOpen(day), isChosen = !isOlder && days.calendar.isDate(day, inSameDayAs: date)
        return Button { choose(day) } label: {
            VStack(spacing: 0) {
                // These keep their size at every text size, as the tabs do. A long press shows them large.
                Text(day.formatted(format(.init().day()))).font(Font(Inter.font(17, isChosen ? 600 : 500)))
                    .foregroundStyle(isChosen ? .white : isOpen ? Color.ink : .closed)
                    .frame(width: 34, height: 34)
                    .background { if isChosen { Circle().fill(color).matchedGeometryEffect(id: "chosen", in: space) } }
                    .padding(.top, 8)
                Text(day.formatted(format(.init().weekday(.abbreviated)))).font(Font(Inter.font(11, isChosen ? 600 : 400)))
                    .foregroundStyle(isChosen ? color : isOpen ? .second : .closed)
                    .frame(height: 14)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: 57, alignment: .top)
        }
        .buttonStyle(PressStyle())
        .disabled(!isOpen)
        .accessibilityLabel(Words.longDay(day, days.calendar.timeZone))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityHint(isOpen ? "" : days.hint(name) ?? "")
        .accessibilityIdentifier("day-\(days.calendar.component(.day, from: day))")
        .accessibilityShowsLargeContentViewer { Text(Words.longDay(day, days.calendar.timeZone)) }
    }

    /// A text that formats a date by itself goes by the clock of this iPhone instead.
    private func format(_ style: Date.FormatStyle) -> Date.FormatStyle {
        var style = style
        style.timeZone = days.calendar.timeZone
        return style
    }
}
