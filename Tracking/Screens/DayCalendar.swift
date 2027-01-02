import SwiftUI

/// Every day of someone's that can be opened, a month at a time, in the panel where the day was.
struct DayCalendar: View {
    let open: OpenDay
    let days: DaysOpen
    /// Why there are no more.
    let sentence: String
    let name: String
    /// Around the open day, and behind all that can be opened.
    let circle: Color
    let band: Color
    let width: CGFloat
    let scale: CGFloat
    let choose: (Date) -> Void

    /// Weeks of seven from the calendar's own first weekday, with the last days of the month before, which fill the first week.
    static func weeks(_ days: DaysOpen, back: Int) -> [[Date]] {
        let calendar = days.calendar
        guard let month = calendar.date(byAdding: .month, value: -back, to: days.today).flatMap({ calendar.dateInterval(of: .month, for: $0) }) else { return [] }
        let lead = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        let count = calendar.dateComponents([.day], from: month.start, to: month.end).day ?? 0
        let all = (-lead..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: month.start) }
        return stride(from: 0, to: all.count, by: 7).map { Array(all[$0..<min($0 + 7, all.count)]) }
    }

    /// How many months have a day that can be opened.
    static func months(_ days: DaysOpen) -> Int {
        let calendar = days.calendar
        guard let first = calendar.dateInterval(of: .month, for: days.first)?.start, let last = calendar.dateInterval(of: .month, for: days.today)?.start else { return 1 }
        return (calendar.dateComponents([.month], from: first, to: last).month ?? 0) + 1
    }

    private static func row(_ weeks: Int) -> CGFloat { weeks > 5 ? 38 : 44 }

    /// The same for every month, so that the panel stays where it is from one to the next.
    static func height(_ sentence: String, width: CGFloat, scale: CGFloat) -> CGFloat {
        let lines = CGFloat(Inter.lines(sentence, 15 * scale, 400, in: width - 2 * ScenePlan.margin))
        return (ScenePlan.margin + 34 * scale + 3 + 20 * scale * lines + 14 + 18 * scale + 5 + 5 * 44 + 29).rounded()
    }

    var body: some View {
        let count = Self.months(days), weeks = Self.weeks(days, back: open.month), calendar = days.calendar
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    Text(title).inter(28, 700, line: 34, tracking: -0.56).id(open.month).transition(.opacity)
                }
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if count > 1 {
                    step("Earlier month", -1, isOpen: open.month < count - 1, count)
                    step("Later month", 1, isOpen: open.month > 0, count)
                }
            }
            .frame(height: 34 * scale)
            .padding(.trailing, -14)
            Text(sentence).inter(15, 400, .second, line: 20, wraps: true).padding(.top, 3)
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { index in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7]).inter(13, 500, .second, line: 18).frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 14)
            .accessibilityHidden(true)
            ZStack(alignment: .topLeading) {
                grid(weeks).id(open.month).transition(.opacity)
            }
            .padding(.top, 5)
        }
        .padding(.horizontal, ScenePlan.margin)
        .padding(.top, ScenePlan.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white)
    }

    private var title: String {
        let date = days.calendar.date(byAdding: .month, value: -open.month, to: days.today) ?? days.today
        var style = Date.FormatStyle().month(.wide)
        style.timeZone = days.calendar.timeZone
        return date.formatted(style)
    }

    private func step(_ label: String, _ step: Int, isOpen: Bool, _ count: Int) -> some View {
        Button { open.turnMonth(by: step, of: count) } label: {
            Chevron(isBack: step < 0, color: isOpen ? .ink : .closed, size: CGSize(width: 8, height: 14)).frame(width: 44, height: 44)
        }
        .buttonStyle(PressStyle())
        .disabled(!isOpen)
        .accessibilityLabel(label)
    }

    private func grid(_ weeks: [[Date]]) -> some View {
        let row = Self.row(weeks.count)
        return VStack(spacing: 0) {
            ForEach(weeks.indices, id: \.self) { index in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        if weeks[index].indices.contains(column) { cell(weeks[index], column, row) } else { Color.clear.frame(height: row) }
                    }
                }
            }
        }
    }

    private func cell(_ week: [Date], _ column: Int, _ row: CGFloat) -> some View {
        let date = week[column], isOpen = days.isOpen(date), isShown = days.calendar.isDate(date, inSameDayAs: open.date)
        func opens(_ steps: Int) -> Bool { days.calendar.date(byAdding: .day, value: steps, to: date).map(days.isOpen) ?? false }
        // Every week has a band of its own, round at both ends.
        let start: CGFloat = column > 0 && opens(-1) ? 0 : 18, end: CGFloat = column < week.count - 1 && opens(1) ? 0 : 18
        return Button { choose(date) } label: {
            Text(date.formatted(number)).inter(17, isShown ? 600 : isOpen ? 500 : 400, isShown ? .white : isOpen ? .ink : .closed, line: 22)
                .frame(maxWidth: .infinity)
                .frame(height: row)
                .background { if isShown { Circle().fill(circle).frame(width: 36, height: 36) } }
                .background {
                    if isOpen {
                        UnevenRoundedRectangle(topLeadingRadius: start, bottomLeadingRadius: start, bottomTrailingRadius: end, topTrailingRadius: end)
                            .fill(band).frame(height: 36)
                    }
                }
        }
        .buttonStyle(PressStyle())
        .disabled(!isOpen)
        .accessibilityLabel(Words.longDay(date, days.calendar.timeZone))
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .accessibilityHint(isOpen ? "" : days.hint(name) ?? "")
    }

    private var number: Date.FormatStyle {
        var style = Date.FormatStyle().day()
        style.timeZone = days.calendar.timeZone
        return style
    }
}

extension Color {
    /// Days and buttons that lead nowhere right now.
    static let closed = Color(uiColor: UIColor { $0.accessibilityContrast == .high ? UIColor(Color(hex: 0x6B6E80)) : UIColor(Color(hex: 0x8D90A0)) })
}

extension DaysOpen {
    /// Why an older day can't be opened, for someone who only hears that it is dimmed.
    func hint(_ name: String) -> String? {
        if let joined, first == joined { return "You joined on \(Words.plainDay(joined, calendar.timeZone))" }
        return days.map { $0 == 0 ? "\(name) keeps past days private" : "\(name) shares \(SharedDays.title($0))" }
    }
}
