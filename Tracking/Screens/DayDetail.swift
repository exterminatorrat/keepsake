import SwiftUI

/// Where everything in the scene of a whole day stands, at the usual and at full height.
struct DayPlan: Equatable {
    let width: CGFloat
    /// How much larger the reader's text is.
    let scale: CGFloat
    /// Where the day began, with a figure's room above it.
    let base: CGFloat
    /// How many lines the place and the state may take.
    let titleLines: Int
    let stateLines: Int
    /// Where the words at the top end.
    let words: CGFloat

    static let rise: CGFloat = 40, flatRise: CGFloat = 28

    /// `kept` is the ground of the person's own panel, which has to stay where it is.
    @MainActor
    init(_ header: DayHeader, width: CGFloat, scale: CGFloat, kept: CGFloat? = nil) {
        self.width = width
        self.scale = scale
        let room = width - 2 * ScenePlan.margin
        titleLines = header.title.isEmpty ? 0 : min(2, Inter.lines(header.title, 17 * scale, 600, in: room))
        // Large text keeps a second line for the legs, whose words are longer, so that the ground stays when one is chosen.
        stateLines = max(Self.isLarge(scale) ? 2 : 1, min(2, Inter.lines(header.state, 15 * scale, 400, in: room - (header.isLive ? 15 * scale : 0))))
        let extra = CGFloat(max(0, titleLines - 1) + (header.second == nil ? 0 : 1) + stateLines - (Self.isLarge(scale) ? 2 : 1))
        words = Self.top(scale) + 22 * scale * CGFloat(titleLines) + (header.second == nil ? 0 : 20 * scale) + (titleLines == 0 ? 0 : 2) + 20 * scale * CGFloat(stateLines)
        base = kept ?? max(222 + 20 * extra, Self.top(scale) + 22 * scale * max(1, CGFloat(titleLines)) + (header.second == nil ? 0 : 20 * scale) + 2 + 20 * scale * CGFloat(stateLines) + 121).rounded()
    }

    static func isLarge(_ scale: CGFloat) -> Bool { DayRows.isStacked(scale) }
    /// Where the place begins, under the name.
    static func top(_ scale: CGFloat) -> CGFloat { ScenePlan.margin + 34 * scale + 4 }

    var isLarge: Bool { Self.isLarge(scale) }
    var ground: DayGround.Frame { .init(width: width, base: base, rise: Self.rise) }
    var height: CGFloat { base + (5 + 50 * scale).rounded() }
    /// At full height only the name stands over a lower ground.
    var flatBase: CGFloat { (ScenePlan.margin + 34 * scale + 66).rounded() }
    var flatHeight: CGFloat { flatBase + (5 + 27 * scale).rounded() }
    var fold: GroundFold { GroundFold(from: base, to: flatBase, scale: Self.flatRise / Self.rise) }
    var button: CGFloat { isLarge ? 60 : 50 }
    /// The totals, or Earlier and Later.
    var strip: CGFloat { isLarge ? 92 : 82 }
}

/// All there is to show about one of someone's days, worked out before any of it is drawn.
struct DayDetail: Equatable {
    enum State: Equatable {
        case ready, loading
        /// It couldn't be read, or there is no connection to read it with.
        case failed
        case nothing
        /// Past days are closed to this group, and today's are only somewhere on the map.
        case closed
    }

    struct Key: Hashable {
        let person: Person
        let day: Date
        let you: DayJournal.Point?
        let group: SharingGroup.ID
        let width: CGFloat
        let scale: CGFloat
        /// Words about time are right for half a minute, and those of a finished day for good.
        let time: Int
        /// What the person's own panel says, which goes on here.
        let words: [String?]
        let offline: GroupPanel.Offline?
    }

    let person: Person
    let span: DaySpan
    let state: State
    let list: DayList
    let header: DayHeader
    /// One for each leg, from the morning on.
    let legs: [DayHeader]
    let totals: [DayTotal]
    /// Nil where nobody stands.
    let figure: Figure?
    /// Somebody was here, and may be anywhere by now.
    let isOld: Bool
    let plan: DayPlan
    let picture: GroundPicture
    let map: MapDay
    private let hasStrip: Bool

    var isReady: Bool { state == .ready }
    /// The whole day in one place. There is nothing to choose and nothing to pull up.
    var isQuiet: Bool { isReady && list.rows.count == 1 }

    /// `today` is the person's own panel, whose ground and words go on here. `old` is the day that was shown before this one.
    @MainActor
    init(_ person: Person, on date: Date, today: PersonDetail?, members: [Person], activities: Activities, group: SharingGroup, width: CGFloat, textScale: CGFloat,
         now: Date, offline: GroupPanel.Offline? = nil, after old: DayDetail? = nil) {
        self.person = person
        let scale = min(1.3, max(0.9, textScale)), saved = activities.people.places(in: group.id), roads = activities.roads, span = DaySpan(date, now: now, calendar: person.calendar)
        self.span = span
        let today = span.isFinished ? nil : today, name = person.isYou ? nil : person.name
        let read = today?.list ?? activities.list(person, in: group.id, on: date)
        let list = read ?? DayList(.empty, on: span)
        self.list = list
        let state: State = switch activities.day(person, in: group.id, on: date) {
        case .notShared: .closed
        case .loading: person.isYou || person.showsDays ? .loading : .closed
        case .failed: .failed
        case .ready: read == nil ? .loading : list.isEmpty ? .nothing : .ready
        }
        self.state = state

        header = switch state {
        case .ready:
            if let today { DayHeader(list, words: today.words, offline: offline.map { Words.recent($0.since ?? person.position?.seenAt ?? now, now: now, person.timeZone) }) }
            else { DayHeader(past: list, zone: Self.town(person, list, members, roads)) }
        case .loading: DayHeader(span, ("", ""))
        case .failed: DayHeader(span, DayHeader.failed(span, isOffline: offline != nil))
        case .nothing: DayHeader(span, DayHeader.empty(span, name: name))
        case .closed: DayHeader(closed: person.name, isOnMap: person.position != nil)
        }
        // While a day is read, everything stays as large as it was.
        let kept = state == .loading && old?.isReady == true ? old : nil
        // Your own panel has a lower ground, and large text needs more room for the words of a leg.
        let isSame = today != nil && !person.isYou && !DayPlan.isLarge(scale)
        let plan = kept?.plan ?? DayPlan(header, width: width, scale: scale, kept: isSame ? today?.plan.ground.base : nil)
        self.plan = plan
        figure = today == nil ? .standing : today?.figure
        isOld = today?.words.isOld ?? false
        if let today, isSame { picture = today.picture } else {
            let ground = DayGround(list, figure: figure ?? .standing, in: plan.ground)
            picture = GroundPicture(ground, bottom: plan.height, scale: scale, names: PersonDetail.names(ground, places: saved, roads: roads), isSparse: textScale > 1.5) { list.clock($0) }
        }
        legs = list.rows.reversed().map { DayHeader($0, in: list) }
        totals = DayTotal.all(list.journal)
        hasStrip = kept?.hasStrip ?? (state == .loading || state == .ready && list.rows.count > 1)
        map = MapDay(list, person: person, isToday: !span.isFinished, isOld: isOld)
    }

    /// The header of one leg, or of the whole day.
    func words(_ leg: Int?) -> DayHeader { leg.flatMap { legs.indices.contains($0) ? legs[$0] : nil } ?? header }

    /// Whose clock the hours go by, if that isn't yours.
    @MainActor
    private static func town(_ person: Person, _ list: DayList, _ members: [Person], _ roads: RoadNames) -> String? {
        let yours = members.last { $0.isYou }?.timeZone ?? .current, day = list.span.start
        guard person.timeZone.secondsFromGMT(for: day) != yours.secondsFromGMT(for: day) else { return nil }
        let town = list.rows.lazy.compactMap(\.point).first.flatMap { roads.address(near: $0)?.town }
        return Words.clock(of: town ?? person.timeZone.identifier.split(separator: "/").last.map { String($0).replacing("_", with: " ") } ?? "")
    }

    // MARK: Heights

    /// What stands between the scene and the week at the usual height.
    func strip(_ stage: Stage, isWhole: Bool) -> CGFloat {
        // Large totals take three lines, which are in the list.
        guard hasStrip, !(plan.isLarge && isWhole && state != .loading) else { return 0 }
        // On a small screen the map goes first.
        let map = stage.tabBar - plan.height - plan.strip - stage.controls - Stage.control
        return map < 200 ? 0 : plan.strip
    }

    /// Where the totals aren't under the ground, they begin the list.
    func totalsAreListed(_ stage: Stage) -> Bool { !totals.isEmpty && strip(stage, isWhole: true) == 0 }

    func heights(_ stage: Stage, isWhole: Bool) -> Panel.Heights {
        func one(_ height: CGFloat) -> Panel.Heights {
            let top = max(stage.home.full, stage.tabBar - height)
            return Panel.Heights(low: top, middle: top, full: top)
        }
        switch state {
        case .failed: return one(note + 16 + plan.button + 20)
        case .nothing, .closed: return one(note)
        case .ready where isQuiet: return one(plan.height)
        case .ready, .loading:
            return Panel.Heights(low: stage.tabBar - (max(plan.words, DayPlan.top(plan.scale) + 44 * plan.scale) + 16).rounded(),
                                 middle: max(stage.home.full, stage.tabBar - plan.height - strip(stage, isWhole: isWhole)), full: stage.home.full)
        }
    }

    /// Where the sky ends under the words of a day that has no ground.
    var note: CGFloat {
        // The plan keeps a line for a state, which a day that has nothing to add doesn't need.
        let spare = header.state.isEmpty ? 20 * plan.scale * CGFloat(plan.stateLines) : 0
        return (plan.words - spare + (state == .failed ? 24 : 32)).rounded()
    }

    // MARK: On the map

    /// What the map shows of the whole day or of one leg. Nil where it stays as it is.
    func target(_ leg: Int?, stage: Stage, isWhole: Bool) -> MapTarget? { fit(leg, stage: stage, isWhole: isWhole)?.target() }

    func fit(_ leg: Int?, stage: Stage, isWhole: Bool) -> RouteFit? {
        let free = Self.free(stage, edge: heights(stage, isWhole: isWhole).middle)
        // Without a day to show the map stays where it was, as it does until it is known whether there is one.
        guard isReady else { return nil }
        guard let leg, let row = list.row(leg: leg) else { return RouteFit(list, in: stage.size, free: free, face: map.face) }
        return RouteFit(row, in: stage.size, free: free, face: map.face(on: leg))
    }

    /// The part of the map that nothing covers, with air for the lines and their names.
    static func free(_ stage: Stage, edge: CGFloat) -> CGRect {
        let top = stage.controls + Stage.control + 14
        return CGRect(x: 32, y: top, width: stage.size.width - 64, height: max(60, edge - 68 - top))
    }
}

extension Inter {
    /// How many lines this takes.
    static func lines(_ text: String, _ size: CGFloat, _ weight: CGFloat, in width: CGFloat) -> Int {
        guard !text.isEmpty else { return 0 }
        let font = font(size, weight)
        let all = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        return max(1, Int((all.height / font.lineHeight).rounded()))
    }
}
