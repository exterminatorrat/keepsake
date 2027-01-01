import SwiftUI

/// How far everyone's day has come in over the map, and someone's own day over that.
/// There is one map and it stays where it is, so what is pushed here is never another map.
@Observable @MainActor
final class EveryoneSlide {
    /// The day everyone's page opens with. Nil when it isn't there.
    private(set) var date: Date?
    /// The map came back in over the page, with the day of the one who was tapped.
    private(set) var isUnder = false
    /// Whether the page is what you look at, from the start of its way in to the start of its way out.
    private(set) var isFront = false

    /// In widths of the screen, to the right of where they belong.
    fileprivate(set) var page: CGFloat = 1
    fileprivate(set) var map: CGFloat = 0
    @ObservationIgnored private var turn = 0
    private static let aside: CGFloat = -0.3

    init(date: Date? = nil) {
        self.date = date
        isFront = date != nil
        if date != nil { (page, map) = (0, Self.aside) }
    }

    func open(_ date: Date, calm: Bool) {
        guard self.date == nil else { return }
        self.date = date
        move(calm) { self.isFront = true; self.page = 0; self.map = Self.aside }
    }

    func close(calm: Bool) {
        move(calm) { self.isFront = false; self.page = 1; self.map = 0 } then: { self.date = nil }
    }

    /// `change` is what the map shows now. Nobody sees it turn, because the page still covers it.
    func openDay(calm: Bool, change: () -> Void) {
        map = 1
        isUnder = true
        change()
        Task { move(calm) { self.isFront = false; self.map = 0; self.page = Self.aside } }
    }

    func closeDay(calm: Bool, change: @escaping () -> Void) {
        move(calm) { self.isFront = true; self.map = 1; self.page = 0 } then: {
            self.isUnder = false
            self.map = Self.aside
            change()
        }
    }

    /// Both are gone at once, because something else is to be seen.
    func drop() {
        turn += 1
        (date, isUnder, isFront, page, map) = (nil, false, false, 1, 0)
    }

    private func move(_ calm: Bool, _ change: @escaping () -> Void, then: @escaping () -> Void = {}) {
        turn += 1
        let turn = turn
        withAnimation(calm ? .easeOut(duration: 0.2) : .spring(duration: 0.44, bounce: 0), completionCriteria: .logicallyComplete, change) { if self.turn == turn { then() } }
    }

    /// Puts something where it is on its way in or out. With Reduce Motion it fades there.
    struct Place: ViewModifier {
        let slide: EveryoneSlide
        let isMap: Bool
        let width: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            let at = isMap ? slide.map : slide.page
            content.offset(x: reduceMotion ? 0 : at * width).opacity(reduceMotion ? 1 - Double(max(0, at)) : 1)
        }
    }
}

/// Everyone's day under each other on one scale of time, in the group's own order.
struct EveryoneScreen: View {
    let stage: Stage
    let group: SharingGroup
    let members: [Person]
    let activities: Activities
    let isFront: Bool
    let back: () -> Void
    let choose: (Person, Date) -> Void

    /// Which day is open. Everyone has their own clock, and the week goes by yours.
    @State private var open: OpenDay
    @ScaledMetric private var textScale: CGFloat = 1

    init(stage: Stage, group: SharingGroup, members: [Person], activities: Activities, date: Date, isFront: Bool, back: @escaping () -> Void, choose: @escaping (Person, Date) -> Void) {
        self.stage = stage
        self.group = group
        self.members = members
        self.activities = activities
        self.isFront = isFront
        self.back = back
        self.choose = choose
        _open = State(initialValue: OpenDay(Activities.you, on: date))
    }

    private var scale: CGFloat { min(1.3, max(0.9, textScale)) }
    private var calendar: Calendar { (members.last { $0.isYou } ?? members.first)?.calendar ?? .current }
    private static let head: CGFloat = Stage.control + 4

    var body: some View {
        let now = activities.now, day = day(open.shown), days = days(now), width = stage.size.width, lane = Lane.height(scale)
        VStack(spacing: 0) {
            // On white there is nothing to float over.
            MapButton(icon: "back.day", label: "Back", ground: .soft, action: back)
                .accessibilityIdentifier("back-everyone")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 16)
                .padding(.top, stage.controls)
                .frame(height: stage.controls + Self.head)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 0) {
                            title(day).padding(.top, 8).padding(.bottom, 16)
                            ZStack(alignment: .top) {
                                VStack(spacing: 0) {
                                    ForEach(day.lanes) { lane in
                                        Lane(lane: lane, width: width, scale: scale) { choose(lane.person, lane.date) }
                                    }
                                }
                                .id(open.shown)
                                .transition(.opacity)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                    .frame(maxHeight: 24 + 34 * scale + day.lanes.reduce(0) { $0 + ($1.state == .notShared ? Lane.closed(scale) : lane) })
                    HoursUnder(day: day, calendar: calendar, width: width, scale: scale)
                    Spacer(minLength: 0)
                }
                if open.isOlder {
                    DayCalendar(open: open, days: days, sentence: sentence(days), name: group.name, circle: .ink, band: .soft, width: width, scale: scale) { turn(to: $0) }
                        .contentShape(.rect)
                        .gesture(DragGesture(minimumDistance: 20).onEnded { drag in
                            if abs(drag.translation.width) > abs(drag.translation.height) {
                                open.turnMonth(by: PageTurn.step(drag.translation.width, drag.velocity.width), of: DayCalendar.months(days))
                            }
                        })
                        .zIndex(1)
                        .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            BottomBar(height: stage.tabs) {
                WeekBar(days: days, date: open.date, color: .ink, name: group.name, isOlder: open.isOlder,
                        older: days.first < days.week(showing: now)[0] ? { open.toggleOlder() } : nil) { turn(to: $0) }
            }
        }
        .background(.white)
        .background { if isFront { EdgeSwipe(action: back) } }
        .task(id: open.shown) { await day.load(activities, in: group.id) }
    }

    private func day(_ date: Date) -> GroupDay {
        GroupDay(members, in: group.id, on: date, activities: activities, frame: .init(width: stage.size.width, base: Lane.base(scale), rise: 26), calendar: calendar)
    }

    private func title(_ day: GroupDay) -> some View {
        HStack(spacing: 7.5 * scale) {
            Text(group.name).inter(28, 700, line: 34, tracking: -0.56).truncationMode(.tail)
            ZStack(alignment: .leading) {
                let words = day.isFinished ? Words.shortDay(open.shown, calendar.timeZone) : "Today"
                Text(words).inter(28, 400, .second, line: 34, tracking: -0.56).fixedSize().id(words).transition(.opacity)
            }
            .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, ScenePlan.margin)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.name), \(day.isFinished ? Words.longDay(open.shown, calendar.timeZone) : "today")")
        .accessibilityAddTraits(.isHeader)
    }

    /// As far back as anybody here shares.
    private func days(_ now: Date) -> DaysOpen {
        let others = members.filter { !$0.isYou && $0.showsDays }
        let most: Int? = others.contains { $0.historyDays == nil } ? nil : others.compactMap(\.historyDays).max() ?? 7
        return DaysOpen(days: most, now: now, calendar: calendar)
    }

    private func sentence(_ days: DaysOpen) -> String {
        guard let most = days.days, most < DaysOpen.longest else { return "Days are kept for \(DaysOpen.longest) days." }
        return "Someone in \(group.name) shares \(SharedDays.title(most))."
    }

    private func turn(to date: Date) {
        let day = day(date)
        open.turn(to: date, calendar: calendar) { await day.load(activities, in: group.id) }
    }
}

/// One person's day, as wide as the screen and in their own colors.
private struct Lane: View {
    let lane: GroupDay.Lane
    let width: CGFloat
    let scale: CGFloat
    let choose: () -> Void

    /// Large text puts what someone is doing under their name.
    private static func isStacked(_ scale: CGFloat) -> Bool { DayRows.isStacked(scale) }
    static func base(_ scale: CGFloat) -> CGFloat { isStacked(scale) ? 110 : 84 }
    static func height(_ scale: CGFloat) -> CGFloat { base(scale) + 21 }
    static func closed(_ scale: CGFloat) -> CGFloat { isStacked(scale) ? 76 : 50 }

    var body: some View {
        if lane.state == .notShared {
            words.frame(height: Self.closed(scale), alignment: .top).background(lane.person.color.sky)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        } else {
            Button(action: choose) { day }
                .buttonStyle(PressStyle())
                .accessibilityLabel(spoken)
                .accessibilityIdentifier("lane-\(lane.person.name)")
        }
    }

    private var spoken: String { [lane.person.name, lane.words.spoken].filter { !$0.isEmpty }.joined(separator: ", ") }

    private var day: some View {
        let color = lane.person.color, base = Self.base(scale), height = Self.height(scale), ground = lane.ground
        return ZStack(alignment: .topLeading) {
            color.sky
            if lane.list?.isEmpty == false {
                GroundView(picture: GroundPicture(lane: ground, bottom: height), color: color)
                if let feet { Face(likeness: lane.person.likeness, size: 30, isDashed: isOld).padding(2.5).background(.white, in: .circle).position(x: feet.x, y: feet.y - 15) }
            } else {
                // Not read yet, or nothing to show.
                color.mid.opacity(0.38).frame(height: height - base).offset(y: base)
            }
            words
            Chevron(color: .closed, size: CGSize(width: 7, height: 12)).offset(x: width - 23, y: 15)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    private var isOld: Bool { if case .lastSeen = lane.ground.end { true } else { false } }

    /// Where the face stands on the line. Nobody is there during missing time, or while someone shares nothing.
    private var feet: CGPoint? {
        switch lane.ground.end {
        case .here: lane.ground.stand(width: 30)
        case .lastSeen(let point): CGPoint(x: max(28, point.x - 24), y: point.y)
        case .paused: nil
        }
    }

    private var words: some View {
        let isStacked = Self.isStacked(scale)
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(lane.person.name).inter(17, 600, line: 22).layoutPriority(1)
            HStack(spacing: 4) {
                Text(lane.words.place).inter(15, 400, .second, line: 22).truncationMode(.tail)
                if !lane.words.time.isEmpty { Text(lane.words.time).inter(15, 400, .second, line: 22).fixedSize() }
            }
        }
        .padding(.top, 10)
        .padding(.leading, ScenePlan.margin)
        .padding(.trailing, 35)
        .frame(width: width, alignment: .leading)
    }
}

/// The hours under the last lane, which belong to all of them.
private struct HoursUnder: View {
    let day: GroupDay
    let calendar: Calendar
    let width: CGFloat
    let scale: CGFloat

    var body: some View {
        // The same rule as under one person's ground: in the middle of its minute, but as far from the edge as all other text, and left out where it would touch Now.
        let right = day.isFinished ? width - ScenePlan.margin : width - 46 - 24 - 8
        ZStack(alignment: .topLeading) {
            ForEach(day.hours, id: \.date) { mark in
                let text = Words.recent(mark.date, now: mark.date, calendar.timeZone), half = (text as NSString).size(withAttributes: [.font: Inter.font(13 * scale, 400)]).width / 2
                let x = max(ScenePlan.margin + half, mark.x)
                if x + half <= right { Text(text).inter(13, 400, .second, line: 18).fixedSize().position(x: x, y: 10 + 9 * scale) }
            }
            if !day.isFinished {
                Text("Now").inter(13, 700, .white, line: 18).fixedSize().frame(minWidth: 48, minHeight: 24).background(Color.ink, in: .capsule)
                    .position(x: width - 46, y: 10 + 9 * scale)
            }
        }
        .frame(height: 48)
        .accessibilityHidden(true)
    }
}
