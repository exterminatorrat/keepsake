import MapKit
import SwiftUI

/// What a group sees of you right now, and the switch that stops it.
struct LocationSharingPage: View {
    let sharing: YourSharing
    let group: SharingGroup
    let you: Person
    /// No other page lies over it.
    let isFront: Bool
    @Environment(\.openRoute) private var open
    @Environment(\.startRecording) private var startRecording

    private var isOn: Bool { sharing.isOn(group.id) }
    private var isLive: Bool { isOn && sharing.access != .off }

    var body: some View {
        SettingsPageView(title: "Location sharing", subtitle: group.name) {
            SharingPicture(you: sharing.people.yourLikeness, point: you.position?.point, isLive: isLive, badge: isOn ? .needsAccess : .paused)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).inter(22, 700, line: 28, tracking: -0.4, wraps: true).lineLimit(3)
                Text(line).inter(15, 400, .second, line: 20, tracking: -0.17, wraps: true)
            }
            .rising(title)
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            SettingsLine().padding(.top, 12)
            Toggle(isOn: Binding { isOn } set: { change($0) }) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Share my location").inter(17, 600, line: 22, tracking: -0.19, wraps: true)
                    Text(isOn ? seen : "Paused").inter(15, 400, .second, line: 20, tracking: -0.17, wraps: true).contentTransition(.opacity)
                }
            }
            .toggleStyle(SwitchStyle())
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: 72)
            .sensoryFeedback(trigger: isOn) { _, on in on ? .impact(weight: .light) : .impact(flexibility: .soft) }
            SettingsNote(text: isOn ? "Turn it off to pause, for as long as you like. Only \(group.name) is affected." : "Turn it on and they see you again right away.")
                .padding(.top, 4)
            SettingsLine().padding(.top, 16)
            if !isOn {
                SettingsRow(plain: "Activity and history", value: SettingsValue(SharedDays.title(group.historyDays))) { open(.settings(.history(group.id))) }
            }
            SettingsRow(plain: "iPhone location access", value: sharing.accessValue, hasLine: false) { open(.settings(.access)) }
        }
        .animation(.easeOut(duration: 0.2), value: isOn)
        // The same as on the first page: what changes under another page is done at once.
        .transaction(value: sharing.access) { if !isFront { $0.disablesAnimations = true } }
    }

    private var title: String {
        if !isOn { return "They can’t see you live" }
        if sharing.access == .off { return "Keepsake can’t see where you are" }
        guard let point = you.position?.point else { return "Waiting for your first place" }
        return sharing.activities.roads.near(point)
    }

    private var line: String {
        if isLive { return you.position == nil ? "\(group.name) sees it as soon as it’s here" : "What \(group.name) sees right now" }
        return Reach.past(group.name, days: group.historyDays) ?? "\(group.name) can’t open your past days either."
    }

    private var seen: String {
        let count = sharing.access == .off ? 0 : sharing.reach(of: group)
        return count == 0 ? "Nobody can see you" : "\(Reach.people(count)) can see you"
    }

    private func change(_ on: Bool) {
        sharing.people.setSharing(on, with: group.id)
        // Nobody gets a place from an iPhone that doesn't record.
        if on { startRecording() }
    }
}

/// Your pin on a still of the map. When you pause, the color leaves it and the pin lets go of the place.
private struct SharingPicture: View {
    let you: Likeness
    let point: DayJournal.Point?
    let isLive: Bool
    let badge: Badge
    @State private var still: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let size = CGSize(width: 370, height: 256)
    /// The middle of the face, and the place under its tip.
    private static let face: CGFloat = 102, tip = face + MapPin.Size.chosen.rise

    var body: some View {
        let hasPlace = point != nil
        ZStack(alignment: .top) {
            Color(hex: 0xEDEEF1)
            if let still {
                Image(uiImage: still).resizable().scaledToFill().frame(height: Self.size.height)
                    .saturation(isLive ? 1 : 0).opacity(isLive ? 1 : 0.55)
                    .transition(.opacity)
            }
            Circle().fill(you.color.ink.opacity(0.2)).frame(width: 68, height: 68)
                .scaleEffect(isLive ? 1 : 0.3, anchor: .init(x: 0.5, y: 0.1)).opacity(isLive && hasPlace ? 1 : 0)
                .padding(.top, Self.tip - 34)
            ZStack(alignment: .top) {
                MapPin(likeness: you, size: .chosen, isLive: true, badge: nil).opacity(isLive ? 1 : 0)
                ZStack {
                    Circle().fill(.white).shade(0x17172F, 0.16, y: 2, blur: 6)
                    Circle().fill(you.color.ink).opacity(isLive ? 1 : 0)
                    Face(likeness: you, size: 84)
                    // Twenty-five whole dashes go around.
                    Circle().stroke(you.color.ink, style: StrokeStyle(lineWidth: 1.5, dash: [6.4, 4.156]))
                        .frame(width: 84, height: 84).opacity(isLive ? 0 : 1)
                    BadgeView(badge: badge, color: you.color.ink).scaleEffect(30 / 26).offset(x: 30, y: 30).opacity(isLive ? 0 : 1)
                }
                .frame(width: 90, height: 90)
                .padding(.top, -3)
            }
            .padding(.top, Self.face - 42)
            .opacity(hasPlace || !isLive ? 1 : 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.size.height)
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.35), value: isLive)
        .accessibilityHidden(true)
        .task(id: point) {
            guard let point else { return }
            let unit = 1.9
            var place = MKMapPoint(point.coordinate)
            // The place belongs under the tip, which is below the middle.
            place.y -= unit * MKMapPointsPerMeterAtLatitude(point.latitude) * (Self.tip - Self.size.height / 2)
            let image = await MapScene.picture(of: place, unit: unit, size: Self.size, photos: false)
            guard let image, !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { still = image }
        }
    }
}

extension View {
    /// New words come up into the place of the old ones, and nothing under them moves.
    func rising(_ words: String) -> some View { modifier(Rising(words: words)) }
}

private struct Rising: ViewModifier {
    let words: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ZStack(alignment: .topLeading) {
            content.id(words).transition(.asymmetric(
                insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 8)).animation(.easeOut(duration: 0.2).delay(0.1)),
                removal: .opacity.animation(.easeOut(duration: 0.12))))
        }
    }
}

// MARK: Days

/// Which of your days a group can open, on the days themselves.
struct HistoryPage: View {
    let sharing: YourSharing
    let group: SharingGroup
    let you: Person
    /// What you chose, ahead of the answer from the server.
    @State private var wish: Wish?
    @State private var problem: String?
    @Environment(\.openRoute) private var open

    private struct Wish: Equatable { let days: Int? }

    private var days: Int? { wish.map(\.days) ?? group.historyDays }

    var body: some View {
        let now = sharing.activities.now, calendar = Demo.calendar ?? .current
        SettingsPageView(title: "Activity and history", subtitle: group.name) {
            Text(SharedDays.title(today: now, calendar: calendar)).inter(28, 700, line: 34, tracking: -0.56, wraps: true)
                .padding(.horizontal, 16).padding(.top, 8).accessibilityAddTraits(.isHeader)
            MarkedDays(today: now, days: days, calendar: calendar).padding(.top, 14)
            DaysBar(days: days, choose: choose).padding(.horizontal, 16).padding(.top, 16)
            VStack(alignment: .leading, spacing: 0) {
                SettingsNote(text: problem ?? SharedDays.line(group.name, days: days), color: problem == nil ? .second : .destructive).padding(.top, 12)
                if days == 0 {
                    SettingsLine().padding(.top, 25)
                    SettingsRow(plain: "Location sharing", value: sharing.value(group.id), hasLine: false) { open(.settings(.sharing(group.id))) }
                } else { today(now) }
            }
            .rising(days == 0 ? "none" : "some")
            .animation(.easeOut(duration: 0.2), value: days == 0)
        }
        .task(id: group.historyDays) { await sharing.activities.load(you, in: group.id, on: now) }
    }

    private func choose(_ days: Int?) {
        guard days != self.days else { return }
        let mine = Wish(days: days)
        wish = mine
        problem = nil
        Task {
            do {
                try await sharing.people.shareHistory(days: days, with: group.id)
                if wish == mine { wish = nil }
            } catch {
                guard wish == mine else { return }
                wish = nil
                problem = "Didn’t work. Try again."
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    @ViewBuilder private func today(_ now: Date) -> some View {
        let rows = TodayRow.rows(sharing.activities.journal(you, in: group.id, on: now), now: now, zone: you.timeZone) { sharing.activities.roads.near($0) }
        if !rows.isEmpty {
            SettingsSection(title: "Today, as they see it", top: 25) {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.title).inter(17, 600, line: 22, tracking: -0.19)
                            Text(row.detail).inter(15, 400, .second, line: 20, tracking: -0.17)
                        }
                        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                        .overlay(alignment: .bottom) { if row.id != rows.last?.id { Color.hairline.frame(height: 1) } }
                        .padding(.leading, 48)
                        .padding(.trailing, 16)
                        .accessibilityElement(children: .combine)
                    }
                }
                .background(alignment: .topLeading) { rail(rows) }
            }
        }
    }

    /// Now at the top, where it started at the end, and small dots between them.
    private func rail(_ rows: [TodayRow]) -> some View {
        GeometryReader { proxy in
            let step = proxy.size.height / CGFloat(rows.count)
            ForEach(rows) { row in
                let y = step * (CGFloat(row.id) + 0.5)
                if row.isStop {
                    if row.id == 0 { Circle().fill(PersonColor.your.ink).frame(width: 14, height: 14).position(x: 28, y: y) }
                    else { Circle().strokeBorder(PersonColor.your.ink, lineWidth: 2.5).frame(width: 14, height: 14).position(x: 28, y: y) }
                }
            }
            Path { path in
                let first = step * 0.5 + (rows[0].isStop ? 14 : -16), last = step * (CGFloat(rows.count) - 0.5) + (rows[rows.count - 1].isStop ? -14 : 16)
                var y = first
                while y <= last {
                    let isOnStop = rows.contains { $0.isStop && abs(step * (CGFloat($0.id) + 0.5) - y) < 11 }
                    if !isOnStop { path.addEllipse(in: CGRect(x: 26, y: y - 2, width: 4, height: 4)) }
                    y += 8
                }
            }
            .fill(PersonColor.your.ink)
        }
        .accessibilityHidden(true)
    }
}

/// One thing that happened today, as a group reads it.
struct TodayRow: Identifiable, Equatable {
    let id: Int
    let title: String
    let detail: String
    let isStop: Bool

    /// The newest three, without the silences between them.
    static func rows(_ journal: DayJournal?, now: Date, zone: TimeZone, near: (DayJournal.Point) -> String) -> [TodayRow] {
        let entries = (journal?.entries ?? []).filter { if case .gap = $0.kind { false } else { true } }.suffix(3).reversed()
        return entries.enumerated().map { index, entry in
            switch entry.kind {
            case .stop(let stop):
                TodayRow(id: index, title: near(stop.point),
                         detail: index == 0 ? "Since \(Words.recent(entry.start, now: now, zone))" : "Until \(Words.recent(entry.end, now: now, zone))", isStop: true)
            case .journey(let journey):
                TodayRow(id: index, title: "\(verb(journey.movement)) \(Words.distance(journey.meters))", detail: Words.duration(entry.duration), isStop: false)
            case .gap: TodayRow(id: index, title: "", detail: "", isStop: false)
            }
        }
    }

    private static func verb(_ movement: Movement) -> String {
        switch movement {
        case .walking: "Walked"
        case .running: "Ran"
        case .cycling: "Cycled"
        case .automotive: "Drove"
        case .stationary, .unknown: "Moved"
        }
    }
}

/// Five weeks that end with this one. What the group can open lies on a band. It looks like the calendar over the map, `DayCalendar`.
private struct MarkedDays: View {
    let today: Date
    let days: Int?
    let calendar: Calendar
    /// How many days of the band are there, counted back from today.
    @State private var reach: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(today: Date, days: Int?, calendar: Calendar) {
        self.today = today
        self.days = days
        self.calendar = calendar
        _reach = State(initialValue: Self.reach(days))
    }

    /// More than the five weeks hold, for "All".
    private static func reach(_ days: Int?) -> CGFloat { CGFloat(min(days ?? 40, 40)) }

    var body: some View {
        let weeks = SharedDays.weeks(today: today, calendar: calendar)
        VStack(spacing: 5) {
            HStack(spacing: 0) {
                ForEach(Array((weeks.first ?? []).enumerated()), id: \.offset) { _, day in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[calendar.component(.weekday, from: day) - 1])
                        .inter(13, 500, .second, line: 18).frame(maxWidth: .infinity)
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { row, week in
                    HStack(spacing: 0) { ForEach(week, id: \.self) { day($0) } }
                        .frame(height: 44)
                        .background { Band(reach: reach, last: index(today, weeks) - row * 7).fill(PersonColor.your.avatar).frame(height: 36) }
                }
            }
        }
        .padding(.horizontal, 16)
        .onChange(of: days) { old, new in
            let from = Self.reach(old), to = Self.reach(new)
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: min(0.35, max(0.12, 0.012 * abs(to - from))))) { reach = to }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func index(_ day: Date, _ weeks: [[Date]]) -> Int {
        calendar.dateComponents([.day], from: weeks.first?.first ?? day, to: calendar.startOfDay(for: day)).day ?? 0
    }

    private func day(_ date: Date) -> some View {
        let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: today)).day ?? 0
        let isShared = SharedDays.isShared(date, days: days, today: today, calendar: calendar), isToday = ago == 0
        return Text("\(calendar.component(.day, from: date))")
            .inter(17, isToday ? 600 : isShared ? 500 : 400, isToday && isShared ? .white : isShared || isToday ? .ink : .closed, line: 22)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background {
                if isToday {
                    if isShared { Circle().fill(PersonColor.your.ink).frame(width: 36, height: 36) }
                    else { Circle().strokeBorder(PersonColor.your.ink, lineWidth: 1.5).frame(width: 36, height: 36) }
                }
            }
            // Days to come would read as shared.
            .opacity(ago < 0 ? 0 : 1)
    }

    private var spoken: String {
        if days == 0 { return "No days shared" }
        guard let days else { return "Shared: every day" }
        var style = Date.FormatStyle(locale: calendar.locale ?? .current).day().month(.wide)
        style.timeZone = calendar.timeZone
        if days == 1 { return "Shared: \(today.formatted(style))" }
        let first = calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
        return "Shared: \(first.formatted(style)) to \(today.formatted(style))"
    }

    /// The part of the band in one row, while it grows too.
    private struct Band: Shape {
        var reach: CGFloat
        /// Where today is, counted from this row's first day.
        let last: Int

        nonisolated var animatableData: CGFloat {
            get { reach }
            set { reach = newValue }
        }

        func path(in rect: CGRect) -> Path {
            // Round at both ends of every week, from the edge of its first day to the edge of its last.
            let wide = rect.width / 7, end = min(7, CGFloat(last) + 1), start = max(0, CGFloat(last) + 1 - reach)
            guard start < end, reach > 0 else { return Path() }
            return Path(roundedRect: CGRect(x: rect.minX + start * wide, y: rect.minY, width: (end - start) * wide, height: rect.height), cornerRadius: 18, style: .circular)
        }
    }
}

/// Five choices in one bar. The widths follow the words.
private struct DaysBar: View {
    let days: Int?
    let choose: (Int?) -> Void
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 0) {
            ForEach(SharedDays.choices, id: \.self) { choice in
                let isOn = choice == days
                Button { choose(choice) } label: {
                    Text(SharedDays.title(choice)).inter(15, 600, isOn ? .ink : .clear, line: 20, tracking: -0.17)
                        .overlay { if !isOn { Text(SharedDays.title(choice)).inter(15, 500, .second, line: 20, tracking: -0.17) } }
                        .padding(.horizontal, type > .xxLarge ? 6 : 18)
                        .frame(maxHeight: .infinity)
                        .background {
                            if isOn {
                                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white).shade(0x17172F, 0.1, y: 1, blur: 3)
                                    .matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                if choice != nil { Spacer(minLength: 0) }
            }
        }
        .padding(4)
        .frame(height: 50)
        .background(Color.soft, in: .rect(cornerRadius: 16, style: .continuous))
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0), value: days)
        .sensoryFeedback(.selection, trigger: days)
    }
}
