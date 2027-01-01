import SwiftUI

/// All there is to show about someone, worked out before any of it is drawn.
struct PersonDetail: Equatable {
    enum Day: Equatable { case loading, failed, notShared, ready(DayJournal) }

    struct Key: Hashable {
        let person: Person
        let you: DayJournal.Point?
        let group: SharingGroup.ID
        let width: CGFloat
        let scale: CGFloat
        /// Words about time are right for half a minute.
        let time: Int
        let status: [String?]
    }

    let person: Person
    let words: PersonWords
    /// Nil where nobody stands.
    let figure: Figure?
    let plan: ScenePlan
    let picture: GroundPicture
    let day: Day
    /// The day so far, in parts.
    let list: DayList

    var hasDirections: Bool { !person.isYou && person.position != nil && person.sharing != .paused }
    /// Large text puts one button under the other.
    var isStacked: Bool { plan.scale > 1.15 }
    var button: CGFloat { isStacked ? 60 : 50 }
    /// The row with the switch for sharing your own place.
    var sharing: CGFloat { (24 + 46 * plan.scale).rounded() }
    /// What has to show at the usual height, down to the tabs.
    var needed: CGFloat {
        if person.isYou { return plan.height + sharing + button + 16 }
        return plan.height + 16 + (hasDirections && isStacked ? 2 * button + 12 : button) + 16
    }

    @MainActor
    init(_ person: Person, members: [Person], activities: Activities, group: SharingGroup.ID, width: CGFloat, textScale: CGFloat, now: Date, status: RecordingStatus? = nil) {
        self.person = person
        let scale = min(1.3, max(0.9, textScale)), roads = activities.roads, saved = activities.people.places(in: group)
        let you = members.last { $0.isYou }?.position?.point
        let journal = activities.journal(person, in: group, on: now)
        // Only what needs a word from you replaces where you are.
        words = status.map { PersonWords(title: $0.title, second: $0.detail) }
            ?? PersonWords(person, journal: journal, places: saved, roads: roads, you: you, now: now)
        let isLive = person.isLive(now: now)
        figure = person.sharing == .paused || person.position == nil ? nil : isLive ? Figure(DayLine.Way(person.movement)) : .standing
        let list = activities.list(person, in: group, on: now)
            ?? DayList(.empty, on: DaySpan(now, now: now, calendar: person.calendar), ending: person.ending(nil, now: now)), stander = figure ?? .standing
        self.list = list
        func lay(_ frame: DayGround.Frame) -> DayGround { DayGround(list, figure: stander, in: frame) }
        // The same ground twice: first to see how high they stand, and then where the words leave room for it.
        let rise = ScenePlan.rise(isYou: person.isYou)
        plan = ScenePlan(words, isYou: person.isYou, figure: stander, stands: -lay(.init(width: width, base: 0, rise: rise)).level, width: width, scale: scale)
        let ground = lay(plan.ground)
        picture = GroundPicture(ground, bottom: plan.height, scale: scale, names: Self.names(ground, places: saved, roads: roads), isSparse: textScale > 1.5) { list.clock($0) }
        day = switch activities.day(person, in: group, on: now) {
        case .loading: .loading
        case .failed: .failed
        case .notShared: .notShared
        case .ready: journal.map { .ready($0) } ?? .loading
        }
    }

    /// The part of town each stop of a ground is in, or your own name for the place.
    @MainActor
    static func names(_ ground: DayGround, places: [SavedPlace], roads: RoadNames) -> [String?] {
        once(ground.stops.map { stop in places.first { $0.contains(stop.place) }?.name ?? roads.address(near: stop.place)?.area }, widths: ground.stops.map(\.width))
    }

    /// Two stops in the same part of town say its name once, where there is more room for it.
    static func once(_ names: [String?], widths: [CGFloat]) -> [String?] {
        var names = names
        for index in names.indices.dropFirst() where names[index] != nil && names[index] == names[index - 1] {
            if widths[index] >= widths[index - 1] { names[index - 1] = nil } else { names[index] = nil }
        }
        return names
    }
}

/// Keeps what was worked out about people and their days until something about them changes, so that a panel opens with work already done.
@Observable @MainActor
final class DetailShelf<Key: Hashable, Detail> {
    @ObservationIgnored private var kept: [Key: Detail] = [:]
    /// Goes up when something that was read for these changes, which draws them again.
    private var version = 0

    func detail(_ key: Key, make: () -> Detail) -> Detail {
        _ = version
        if let ready = kept[key] { return ready }
        let new = withObservationTracking(make) { [weak self] in Task { @MainActor in self?.clear() } }
        if kept.count > 24 { kept = [:] }
        kept[key] = new
        return new
    }

    private func clear() {
        guard !kept.isEmpty else { return }
        kept = [:]
        version += 1
    }
}

extension PersonWords {
    /// What a phone says about itself, in place of where someone is.
    init(title: String, second: String?) {
        self.title = title
        self.second = second
    }
}

extension Person {
    /// What is known about the time between the last piece of a day and now.
    func ending(_ line: DayLine?, now: Date) -> DayLine.Ending {
        if sharing == .paused { return .paused(pausedAt ?? line?.legs.last?.end ?? now) }
        return isLive(now: now) ? .now : position.map { .lastSeen($0.seenAt) } ?? .now
    }
}

/// Which of the group is in view, and how far a finger has moved on to the next.
@Observable @MainActor
final class PageTurn {
    /// In pages. Only the offset of a scene reads this, because it changes with every frame.
    var at: CGFloat = 0
    /// The order of the list when the panel opened. Nobody changes places while you look at them.
    private(set) var order: [Person.ID] = []

    func open(_ id: Person.ID, in members: [Person]) {
        order = members.map(\.id)
        at = CGFloat(order.firstIndex(of: id) ?? 0)
    }

    func index(of id: Person.ID) -> Int? { order.firstIndex(of: id) }

    /// A third of the way where there is nobody left.
    func carry(_ move: CGFloat, from index: Int, width: CGFloat) {
        let pages = -move / max(1, width), isEnd = pages < 0 ? index == 0 : index == order.count - 1
        at = CGFloat(index) + (isEnd ? pages / 3 : pages)
    }

    /// Past 80 points or with a flick it goes on, and back when the finger turned around at the end.
    nonisolated static func step(_ move: CGFloat, _ speed: CGFloat) -> Int {
        if abs(speed) > 400 { return speed * move < 0 ? 0 : speed < 0 ? 1 : -1 }
        return abs(move) > 80 ? (move < 0 ? 1 : -1) : 0
    }
}

/// What can be done in someone's panel.
struct PersonActions {
    let close: () -> Void
    let directions: () -> Void
    let openDay: () -> Void
    let openSharing: () -> Void
    let reload: () -> Void
    /// Turns sharing your own place with this group on or off.
    let share: () -> Void
    /// Goes on to the next person or the one before, without a finger.
    let turn: (Int) -> Void

    static var none: PersonActions {
        PersonActions(close: {}, directions: {}, openDay: {}, openSharing: {}, reload: {}, share: {}, turn: { _ in })
    }
}

/// Someone in the one panel over the map. Their scene follows a finger to the next person, and the words under it change.
struct PersonPanel: View {
    let panel: Panel
    let stage: Stage
    let turn: PageTurn
    let detail: PersonDetail
    let other: (Person.ID) -> PersonDetail?
    let group: SharingGroup
    let isSharing: Bool
    let actions: PersonActions

    /// Neighbours that are drawn already. Nobody sees them before a finger moves, so they wait until everything stands still.
    @State private var built: Set<Int> = []
    /// Whose day is drawn under the buttons, where it waits for the panel to open.
    @State private var dayOf: Person.ID?
    @State private var isUp = false
    @State private var bar: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barHeight: CGFloat = 64
    private var rise: PanelRise {
        let full = stage.home.full
        return PanelRise(edge: panel.edge, middle: max(full, stage.tabBar - detail.needed), full: full)
    }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 1) }

    var body: some View {
        let isOpen = panel.nearest == .full, index = turn.index(of: detail.person.id) ?? 0
        ZStack(alignment: .topLeading) {
            // Covers the group's list while one fades into the other.
            Color.white
            ScrollView {
                ZStack(alignment: .topLeading) {
                    PersonPage(detail: detail, group: group, isSharing: isSharing, isOpen: isOpen, isReady: dayOf == detail.person.id || isOpen, rise: reduceMotion ? nil : rise, actions: actions)
                        .padding(.top, detail.plan.height)
                        .id(detail.person.id)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)), removal: .opacity.animation(.easeOut(duration: 0.12))))
                    ForEach(pages(around: index), id: \.self) { page in scene(page, isCurrent: page == index) }
                }
                .frame(width: stage.size.width, alignment: .topLeading)
                .padding(.bottom, stage.size.height - stage.tabBar + 24)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(Demo.startsInList ? UnitPoint(x: 0, y: 0.698) : nil)
            .modifier(ScrollsWhenOpen(panel: panel))
            .onScrollGeometryChange(for: CGFloat.self) { [height = detail.plan.height] geometry in
                min(1, max(0, (geometry.contentOffset.y - height + 24) / 24))
            } action: { _, new in bar = new }

            PersonBar(detail: detail, height: Self.barHeight).opacity(bar).allowsHitTesting(false).accessibilityHidden(true)
            CloseButton(action: actions.close).offset(x: stage.size.width - 54, y: 10)
        }
        .onAppear { withAnimation(spring) { isUp = true } }
        .task(id: index) {
            // The one in view stays drawn while it leaves.
            built.insert(index)
            // One piece at a time, each between two movements, so that none of it is ever felt.
            guard await rests(500) else { return }
            built = built.filter { abs($0 - index) <= 1 }.union([index, index + 1])
            guard await rests(80) else { return }
            built.insert(index - 1)
            guard await rests(80) else { return }
            dayOf = detail.person.id
        }
    }

    /// Waits, and then until no finger moves the panel. False when someone else is in it by now.
    private func rests(_ milliseconds: Int) async -> Bool {
        repeat { try? await Task.sleep(for: .milliseconds(milliseconds)) } while panel.isHeld && !Task.isCancelled
        return !Task.isCancelled
    }

    private func pages(around index: Int) -> [Int] {
        turn.order.indices.filter { page in page == index || built.contains(page) && abs(page - index) <= 1 }
    }

    @ViewBuilder private func scene(_ page: Int, isCurrent: Bool) -> some View {
        if let detail = isCurrent ? detail : other(turn.order[page]) {
            PersonScene(name: detail.person.name, look: detail.person.look, words: detail.words, plan: detail.plan, picture: detail.picture, figure: detail.figure, isUp: isUp)
                .equatable()
                .modifier(Turning(turn: turn, page: page, width: stage.size.width))
                .accessibilityHidden(!isCurrent)
                .accessibilityAction(named: "Next person") { actions.turn(1) }
                .accessibilityAction(named: "Previous person") { actions.turn(-1) }
        }
    }

    /// The only part that is drawn again while a finger moves.
    private struct Turning: ViewModifier {
        let turn: PageTurn
        let page: Int
        let width: CGFloat
        func body(content: Content) -> some View { content.offset(x: (CGFloat(page) - turn.at) * width) }
    }
}

/// Draws someone's panel once where nobody sees it, because the very first time takes several times as long as every other.
struct PersonRehearsal: View {
    let detail: PersonDetail
    let group: SharingGroup

    var body: some View {
        ZStack(alignment: .topLeading) {
            PersonPage(detail: detail, group: group, isSharing: true, isOpen: false, isReady: false, rise: nil, actions: .none)
                .padding(.top, detail.plan.height)
            PersonScene(name: detail.person.name, look: detail.person.look, words: detail.words, plan: detail.plan, picture: detail.picture, figure: detail.figure, isUp: true)
        }
        .opacity(0.01)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A white circle with a cross, 32 wide and answering to 44.
struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Path { path in
                path.move(to: CGPoint(x: 1, y: 1)); path.addLine(to: CGPoint(x: 11, y: 11))
                path.move(to: CGPoint(x: 11, y: 1)); path.addLine(to: CGPoint(x: 1, y: 11))
            }
            .stroke(Color.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 12, height: 12)
            .frame(width: 32, height: 32)
            .background(.white, in: .circle)
            .frame(width: 44, height: 44)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Close")
        .accessibilityIdentifier("close-person")
    }
}

/// What stays of the scene once the day has been pulled over it.
private struct PersonBar: View {
    let detail: PersonDetail
    let height: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(detail.person.name).inter(22, 700, line: 28)
            Text(short).inter(15, 400, detail.words.isOld ? .warning : .second, line: 20)
        }
        .padding(.leading, ScenePlan.margin)
        .padding(.trailing, 64)
        .padding(.top, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(height: height)
        .background(detail.person.color.sky)
        .overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
    }

    private var short: String { detail.words.state.components(separatedBy: ", ").first ?? "" }
}

/// From where to where the panel's edge goes on its way to full height.
private struct PanelRise {
    let edge: PanelEdge
    let middle: CGFloat
    let full: CGFloat
}

/// Shows up along with the panel's edge, so that the room a finger makes is never empty.
private struct ComesWithPanel: ViewModifier {
    let rise: PanelRise?
    let isOpen: Bool

    func body(content: Content) -> some View { content.opacity(shown) }

    private var shown: CGFloat {
        guard let rise, let top = rise.edge.top, rise.middle - rise.full > 1 else { return isOpen ? 1 : 0 }
        return min(1, max(0, (rise.middle - top) / (rise.middle - rise.full) * 2 - 0.1))
    }
}

/// Everything under the scene.
private struct PersonPage: View {
    let detail: PersonDetail
    let group: SharingGroup
    let isSharing: Bool
    /// At full height the day itself is there, and the button that leads to it is gone.
    let isOpen: Bool
    let isReady: Bool
    /// Nil where nothing travels, and one height only fades into the other.
    let rise: PanelRise?
    let actions: PersonActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if detail.person.isYou { yours } else { buttons }
            PersonToday(detail: detail, isReady: isReady, reload: actions.reload)
                .padding(.top, 24)
                .modifier(ComesWithPanel(rise: rise, isOpen: isOpen))
                .accessibilityHidden(!isOpen)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1), value: isOpen)
    }

    /// Someone who keeps past days private has no day to open.
    private var hasDay: Bool { detail.day != .notShared }

    private var viewDay: some View {
        PersonButton(title: "View day", isMain: false, height: detail.button, action: actions.openDay)
            // Directions lies there at full width, and has to be out of the way first.
            .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(detail.hasDirections && !detail.isStacked ? 0.22 : 0)), removal: .opacity.animation(.easeOut(duration: 0.12))))
    }

    @ViewBuilder private var buttons: some View {
        let layout = detail.isStacked ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        if detail.hasDirections || !isOpen && hasDay {
            layout {
                // Lies over the other one, which it uncovers as it gets narrower.
                if detail.hasDirections { PersonButton(title: "Directions", isMain: true, height: detail.button, action: actions.directions).zIndex(1) }
                if !isOpen, hasDay { viewDay }
            }
            .padding(.top, 16)
            .padding(.horizontal, ScenePlan.margin)
        }
    }

    private var yours: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(isSharing ? "Sharing with \(group.name)" : "Not sharing").inter(17, 600, line: 22)
                    Text(audience).inter(15, 400, .second, line: 20)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Switch(isOn: isSharing, label: "Share your location with \(group.name)", action: actions.share)
            }
            .frame(height: detail.sharing)
            .padding(.horizontal, ScenePlan.margin)
            ZStack(alignment: .top) {
                if isOpen {
                    Button(action: actions.openSharing) {
                        HStack {
                            Text("Location sharing").inter(17, 600, line: 22)
                            Spacer()
                            Path { path in
                                path.move(to: CGPoint(x: 1, y: 1)); path.addLine(to: CGPoint(x: 7, y: 7)); path.addLine(to: CGPoint(x: 1, y: 13))
                            }
                            .stroke(Color(hex: 0x777A8E), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .frame(width: 8, height: 14)
                        }
                        .padding(.horizontal, ScenePlan.margin)
                        .frame(height: 60)
                        .overlay(alignment: .top) { Color.hairline.frame(height: 1).padding(.horizontal, ScenePlan.margin) }
                    }
                    .buttonStyle(PressStyle())
                    .transition(.opacity)
                } else {
                    viewDay.padding(.horizontal, ScenePlan.margin)
                }
            }
            .frame(height: 60, alignment: .top)
        }
    }

    /// Who sees you, which is worth a number and not only a name.
    private var audience: String {
        let count = group.memberCount - 1
        guard isSharing else { return "This group can’t see where you are" }
        return count == 1 ? "1 person can see where you are" : count > 1 ? "\(count) people can see where you are" : "Nobody else is here yet"
    }
}

struct PersonButton: View {
    let title: String
    let isMain: Bool
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).inter(17, 600, isMain ? .white : .ink, line: 22)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(isMain ? Color.ink : .soft, in: .rect(cornerRadius: 16, style: .circular))
        }
        .buttonStyle(PressStyle())
    }
}

/// On or off, 51 by 31 whatever the size of the text.
struct Switch: View {
    let isOn: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule().fill(isOn ? Color.teal : Color(hex: 0xC7C9D6)).frame(width: 51, height: 31)
                .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(.white).frame(width: 27, height: 27).padding(2) }
                .padding(.vertical, 7)
        }
        .buttonStyle(PressStyle())
        .animation(.smooth(duration: 0.2), value: isOn)
        .accessibilityRepresentation { Toggle(label, isOn: Binding(get: { isOn }, set: { _ in action() })) }
    }
}
