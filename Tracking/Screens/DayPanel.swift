import SwiftUI

/// One of someone's days in the panel over the map: what it was about, the ground they covered, and every part of it in a list.
/// It lies over the person's own panel, which has the same ground, so at first nothing moves but what is different.
struct DayPanel: View {
    let panel: Panel
    let stage: Stage
    let open: OpenDay
    let detail: DayDetail
    let days: DaysOpen
    let group: String
    /// Counts up with every other day. It comes with the day it belongs to, or one would be a frame ahead of the other.
    let number: Int
    let retry: () -> Void
    let turn: (Date) -> Void

    var body: some View {
        // A day that has come lies over the one that was waited for, and that over the day before.
        let order = Double(number * 2 + (detail.state == .loading ? 0 : 1))
        ZStack(alignment: .topLeading) {
            content.id(order).zIndex(order).transition(.covering)
            if open.isOlder {
                DayCalendar(open: open, days: days, sentence: days.line(detail.person.name, group: group), name: detail.person.name,
                            circle: detail.person.color.ink, band: detail.person.color.avatar, width: stage.size.width, scale: detail.plan.scale, choose: turn)
                    .zIndex(.infinity)
                    .transition(.opacity)
            }
        }
        // A low panel cuts a taller day at the bottom, never at the top.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeOut(duration: 0.25), value: order)
        .animation(.easeOut(duration: 0.25), value: open.isOlder)
        .onChange(of: detail.state) { old, new in
            if old == .loading, new != .loading { AccessibilityNotification.Announcement(detail.span.isFinished ? Words.longDay(detail.span.start, detail.span.zone) : "Today").post() }
        }
    }

    @ViewBuilder private var content: some View {
        switch detail.state {
        case .ready: DayBoard(panel: panel, stage: stage, open: open, detail: detail)
        case .loading: DayWaiting(detail: detail, stage: stage)
        case .failed, .nothing, .closed: DayNote(detail: detail, stage: stage, retry: retry)
        }
    }
}

private extension AnyTransition {
    /// Comes in over what it takes the place of, which stays whole until it can't be seen anymore. So nothing that both have ever fades.
    static var covering: AnyTransition { .asymmetric(insertion: .opacity, removal: .opacity.animation(.linear(duration: 0.01).delay(0.25))) }
}

// MARK: The day

private struct DayBoard: View {
    let panel: Panel
    let stage: Stage
    let open: OpenDay
    let detail: DayDetail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The list waits until everything stands still, because nobody sees it before that.
    @State private var isBuilt = false

    var body: some View {
        // With Reduce Motion nothing travels. One height fades into the other.
        let isFlat = panel.nearest == .full && !detail.isQuiet, fixed: CGFloat? = reduceMotion ? isFlat ? 1 : 0 : nil
        ZStack(alignment: .topLeading) {
            // While one height fades into the other, the person's own panel under both must not show through.
            if reduceMotion {
                VStack(spacing: 0) {
                    detail.person.color.sky.frame(height: detail.plan.flatHeight)
                    Color.white
                }
            }
            ZStack(alignment: .topLeading) {
                DayScene(panel: panel, stage: stage, open: open, detail: detail, isFlat: isFlat, fixed: fixed)
                DayUnder(panel: panel, stage: stage, open: open, detail: detail, isOpen: isFlat, isBuilt: isBuilt || isFlat, fixed: fixed)
                DayHead(panel: panel, stage: stage, open: open, detail: detail, isOpen: isFlat, fixed: fixed)
            }
            .id(fixed)
            .transition(.opacity)
        }
        .animation(.easeOut(duration: 0.2), value: fixed)
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            isBuilt = !Task.isCancelled
        }
    }
}

/// How much of the way from the usual to full height the panel has gone. Below the usual it is less than nothing,
/// so that everything that goes along with the panel's edge moves at its speed.
@MainActor
private func part(_ panel: Panel, _ stage: Stage, _ detail: DayDetail, _ fixed: CGFloat?) -> CGFloat {
    if let fixed { return fixed }
    // Large text makes room under the ground once a leg is chosen. From there on the ground gets lower.
    let middle = detail.heights(stage, isWhole: false).middle, full = stage.home.full
    guard !detail.isQuiet, middle - full > 1, let top = panel.edge.top else { return 0 }
    return (middle - top) / (middle - full)
}

/// The ground with the figure at the end of it, or on the leg that is chosen.
private struct DayScene: View {
    let panel: Panel
    let stage: Stage
    let open: OpenDay
    let detail: DayDetail
    let isFlat: Bool
    let fixed: CGFloat?

    var body: some View {
        let plan = detail.plan, color = detail.person.color, part = part(panel, stage, detail, fixed), leg = open.leg
        ZStack(alignment: .topLeading) {
            color.sky
            GroundView(picture: detail.picture, color: color, leg: leg, fold: plan.fold, part: part, isFlat: isFlat)
            GroundWords(picture: detail.picture, leg: leg, fold: plan.fold, drop: plan.flatHeight - plan.height, part: part)
            DayStander(panel: panel, stage: stage, open: open, detail: detail, fixed: fixed).zIndex(1)
            if !isFlat { finger(leg).zIndex(2) }
        }
        .frame(width: plan.width, height: plan.height, alignment: .topLeading)
        .clipped()
    }

    /// Answers to a tap. Dragging along the ground is the panel's own finger, which knows up from sideways.
    private func finger(_ leg: Int?) -> some View {
        let list = detail.list, ground = detail.picture.ground, band = detail.band
        return Color.clear.contentShape(.rect)
            .frame(height: band.upperBound - band.lowerBound)
            .onTapGesture { point in if !detail.isQuiet { open.choose(ground.tapped(at: point.x), in: list) } }
            .accessibilityElement()
            .accessibilityLabel(detail.person.isYou ? "Your day" : "\(detail.person.name)’s day")
            .accessibilityValue(leg == nil ? "Whole day" : detail.words(leg).spoken)
            .accessibilityIdentifier("ground")
            .accessibilityAdjustableAction { way in
                guard !detail.isQuiet else { return }
                let step = way == .increment ? 1 : -1
                let next = leg.map { ground.leg(step, from: $0) } ?? (step > 0 ? ground.parts.first : ground.parts.last)?.leg
                if let next { open.choose(next, in: list) }
            }
            .accessibilityAction(named: "Whole day") { open.chooseWhole() }
            .offset(y: band.lowerBound)
    }
}

/// Who stands on the ground. It reads the height of the panel itself, as the words and the list do, so that nobody is left standing there while the list goes over the scene.
private struct DayStander: View {
    let panel: Panel
    let stage: Stage
    let open: OpenDay
    let detail: DayDetail
    let fixed: CGFloat?

    private struct Spot: Hashable { let figure: Figure; let left: CGFloat }

    var body: some View {
        // In a place of its own, or whoever goes would drop behind the ground at once instead of fading.
        ZStack(alignment: .topLeading) { stander(detail.person.color, part(panel, stage, detail, fixed), open.leg) }
            .frame(width: detail.plan.width, height: detail.plan.height, alignment: .topLeading)
    }

    @ViewBuilder private func stander(_ color: PersonColor, _ part: CGFloat, _ leg: Int?) -> some View {
        let picture = detail.picture, plan = detail.plan
        if case .paused = picture.ground.end, leg == nil {
            PauseSign(color: color).position(x: picture.ground.frame.now, y: picture.ground.level - 21)
                .modifier(Unfolding(part: part, goes: 0.3))
        } else if let figure = leg == nil ? detail.figure : detail.figure ?? .standing, let stand = picture.stand(figure, on: leg) {
            let isPale = detail.isOld && (leg == nil || leg == picture.ground.parts.last?.leg), drop = plan.fold.drop(stand.feet)
            ZStack(alignment: .topLeading) {
                // Gone while there is still room for it from head to foot.
                FigureView(figure: stand.figure, person: isPale ? color.mid : color.ink, ink: isPale ? color.mid : .ink)
                    .modifier(Unfolding(part: part, drop: drop, goes: 0.3, scale: 0.5))
                    .offset(x: stand.left, y: stand.feet - stand.figure.size.height - stand.figure.lift)
                // At full height there is only room for a face. Its ring hides the end of the line.
                Face(likeness: detail.person.likeness, size: 30).padding(2.5).background(.white, in: .circle)
                    .modifier(Unfolding(part: part, drop: drop, comes: 0.4))
                    .position(x: min(plan.width - 24, stand.left + stand.figure.size.width / 2), y: stand.feet - 15)
            }
            // It never slides: it goes where it was, and comes where it is now.
            .id(Spot(figure: stand.figure, left: stand.left))
            .transition(.swap)
        }
    }
}

private extension OpenDay {
    /// Chosen away from the ground, so VoiceOver has to be told what is up there now.
    func say(_ leg: Int, in detail: DayDetail) {
        choose(leg, in: detail.list)
        AccessibilityNotification.Announcement(detail.words(leg).spoken).post()
    }
}

extension DayDetail {
    /// Where a finger that goes sideways means the ground and not the panel.
    var band: ClosedRange<CGFloat> { plan.base - 60...plan.height }
}

/// The name and the day, how far, and the words about the day or about one leg.
private struct DayHead: View {
    let panel: Panel
    let stage: Stage
    let open: OpenDay
    let detail: DayDetail
    let isOpen: Bool
    let fixed: CGFloat?

    var body: some View {
        let header = detail.words(open.leg)
        DayHeading(name: detail.person.name, header: header, plan: detail.plan, words: Unfolding(part: part(panel, stage, detail, fixed), goes: 1.0 / 3))
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(detail.person.name), \(header.spoken)")
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("day-header")
            .accessibilitySortPriority(2)
    }
}

/// The same lines in the same places for every state of a day.
private struct DayHeading<Words: ViewModifier>: View {
    let name: String
    let header: DayHeader
    let plan: DayPlan
    /// What happens to everything under the name.
    let words: Words

    var body: some View {
        let scale = plan.scale
        ZStack(alignment: .topLeading) {
            HStack(alignment: .top, spacing: 12) {
                HStack(spacing: 7.5 * scale) {
                    Text(name).inter(28, 700, line: 34, tracking: -0.56).truncationMode(.tail)
                    // In one step, or for a moment there would only be a name.
                    Text(header.day).inter(28, 400, .second, line: 34, tracking: -0.56).fixedSize()
                        .contentTransition(.identity).animation(nil, value: header.day)
                        .layoutPriority(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let distance = header.distance {
                    Text(distance).inter(15, 400, .second, line: 20).fixedSize().padding(.top, 7 * scale + 2).transition(.swap)
                }
            }
            .padding(.top, ScenePlan.margin)
            lines.id(header.title + header.state).transition(.swap)
                .padding(.top, DayPlan.top(scale))
                .modifier(words)
        }
        .padding(.horizontal, ScenePlan.margin)
        .frame(width: plan.width, alignment: .topLeading)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !header.title.isEmpty { Text(header.title).inter(17, 600, line: 22, wraps: true).lineLimit(max(1, plan.titleLines)) }
            if let second = header.second { Text(second).inter(15, 400, .second, line: 20) }
            if !header.state.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    if header.isLive { Circle().fill(Color(hex: 0x31AD69)).frame(width: 8 * min(1.25, plan.scale), height: 8 * min(1.25, plan.scale)).frame(height: 20 * plan.scale) }
                    Text(header.state).inter(15, 400, header.isOld ? .warning : .second, line: 20, wraps: true).lineLimit(2)
                }
                .padding(.top, header.title.isEmpty ? 0 : 2)
            }
        }
    }
}

/// Everything under the ground, on white: how far or Earlier and Later at the usual height, and the whole list at full height.
private struct DayUnder: View {
    let panel: Panel
    let stage: Stage
    let open: OpenDay
    let detail: DayDetail
    let isOpen: Bool
    let isBuilt: Bool
    let fixed: CGFloat?
    @State private var hasMore = true

    private static let foot: CGFloat = 34

    var body: some View {
        let plan = detail.plan, part = part(panel, stage, detail, fixed), height = stage.size.height - stage.home.full - plan.flatHeight
        ZStack(alignment: .topLeading) {
            Color.white
            if isBuilt && !detail.isQuiet {
                list.frame(height: height)
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.white.opacity(0), .white], startPoint: .top, endPoint: .bottom).frame(height: Self.foot)
                            .padding(.bottom, stage.tabs)
                            .opacity(hasMore ? 1 : 0)
                            .allowsHitTesting(false)
                    }
                    .modifier(Unfolding(part: part, comes: 0.3))
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)
            }
            DayStrip(stage: stage, open: open, detail: detail)
                .modifier(Unfolding(part: part, goes: 0.3))
                .allowsHitTesting(!isOpen)
                .accessibilityHidden(isOpen)
        }
        .frame(width: plan.width, height: height, alignment: .topLeading)
        .modifier(Unfolding(part: part, drop: plan.flatHeight - plan.height))
        .offset(y: plan.height)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                if detail.totalsAreListed(stage) { Totals(totals: detail.totals, plan: detail.plan, color: detail.person.color).frame(maxWidth: .infinity, alignment: .topLeading) }
                DayRows(list: detail.list, color: detail.person.color, scale: detail.plan.scale, chosen: open.leg) { row in
                    // The map is covered here, so what was chosen could not be seen.
                    if open.leg != row.leg { open.say(row.leg, in: detail) }
                    panel.move(to: .middle)
                }
            }
            .padding(.bottom, stage.tabs + 16)
        }
        .scrollIndicators(.hidden)
        .modifier(ScrollsWhenOpen(panel: panel))
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height < $0.contentSize.height - 20 } action: { _, new in
            withAnimation(.easeOut(duration: 0.15)) { hasMore = new }
        }
    }
}

private struct DayStrip: View {
    let stage: Stage
    let open: OpenDay
    let detail: DayDetail

    var body: some View {
        let plan = detail.plan
        ZStack(alignment: .topLeading) {
            if let leg = open.leg {
                if detail.strip(stage, isWhole: false) > 0 {
                    HStack(spacing: 12) {
                        StepButton(title: "Earlier", step: -1, height: plan.button, go: step(-1, leg))
                        StepButton(title: "Later", step: 1, height: plan.button, go: step(1, leg))
                    }
                    .padding(.horizontal, ScenePlan.margin)
                    .padding(.top, 16)
                    .transition(.swap)
                }
            } else if detail.strip(stage, isWhole: true) > 0 {
                Totals(totals: detail.totals, plan: plan, color: detail.person.color).transition(.swap)
            }
        }
        .frame(width: plan.width, height: plan.strip, alignment: .topLeading)
    }

    private func step(_ step: Int, _ leg: Int) -> (() -> Void)? {
        guard let next = detail.picture.ground.leg(step, from: leg) else { return nil }
        return { open.say(next, in: detail) }
    }
}

/// To the leg before or after.
private struct StepButton: View {
    let title: String
    let step: Int
    let height: CGFloat
    /// Nil at either end of the day.
    let go: (() -> Void)?

    var body: some View {
        let color = go == nil ? Color(hex: 0x8D90A0) : .ink
        Button { go?() } label: {
            Text(title).inter(17, 600, color, line: 22)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .overlay(alignment: step < 0 ? .leading : .trailing) { Chevron(isBack: step < 0, color: color).padding(.horizontal, 16) }
                .background(Color.soft, in: .rect(cornerRadius: 16, style: .circular))
        }
        .buttonStyle(PressStyle())
        .disabled(go == nil)
        .accessibilityIdentifier(title.lowercased())
    }
}

/// 7 wide and 13 high.
struct Chevron: View {
    var isBack = false
    let color: Color
    var size = CGSize(width: 7, height: 13)

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 1, y: 1)); path.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2)); path.addLine(to: CGPoint(x: 1, y: size.height - 1))
        }
        .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .frame(width: size.width, height: size.height)
        .scaleEffect(x: isBack ? -1 : 1)
        .flipsForRightToLeftLayoutDirection(true)
    }
}

/// How long and how far, one for each way of getting somewhere.
private struct Totals: View {
    let totals: [DayTotal]
    let plan: DayPlan
    let color: PersonColor

    var body: some View {
        if plan.isLarge { lines } else { cells }
    }

    private var cells: some View {
        let width = (plan.width - 2 * ScenePlan.margin - 27) / 3
        return HStack(alignment: .top, spacing: 13.5) {
            ForEach(totals) { total in
                VStack(alignment: .leading, spacing: 0) {
                    sample(total, width - 8).padding(.top, 12)
                    Text(total.value).inter(17, 600, line: 22).padding(.top, 6)
                    // Where both don't fit, how far is in the list too.
                    ViewThatFits(in: .horizontal) {
                        Text(total.words).inter(13, 400, .second, line: 18)
                        Text(total.title).inter(13, 400, .second, line: 18)
                    }
                    .padding(.top, 1)
                }
                .frame(width: width, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(total.spoken)
            }
        }
        .padding(.leading, ScenePlan.margin)
        .frame(height: 82, alignment: .top)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(totals) { total in
                HStack(spacing: 0) {
                    sample(total, 44).padding(.trailing, 16)
                    Text(total.value).inter(17, 600, line: 22).fixedSize()
                    Text(total.words).inter(13, 400, .second, line: 18).padding(.leading, 12)
                }
                .frame(minHeight: 34)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(total.spoken)
            }
        }
        .padding(.horizontal, ScenePlan.margin)
        .padding(.vertical, 12)
    }

    /// A piece of the line as the ground has it, 8 high.
    private func sample(_ total: DayTotal, _ width: CGFloat) -> some View {
        let pen = DayPen.full(total.isMissing ? .driving : total.way), free = pen.width / 2
        return Path { $0.addLines([CGPoint(x: free, y: 4), CGPoint(x: width - free, y: 4)]) }
            .stroke(total.isMissing ? color.mid.opacity(0.55) : color.ink, style: pen.style(over: width - 2 * free))
            .frame(width: width, height: 8)
    }
}

// MARK: Without a day

/// What nobody knows yet, in the size of the day before.
private struct DayWaiting: View {
    let detail: DayDetail
    let stage: Stage

    var body: some View {
        let plan = detail.plan, color = detail.person.color, scale = plan.scale
        ZStack(alignment: .topLeading) {
            Color.white
            color.sky.frame(height: plan.height)
            color.mid.opacity(0.38).frame(height: plan.height - plan.base).offset(y: plan.base)
            bar(214, 14, color.avatar).offset(x: 16, y: DayPlan.top(scale) + 3)
            bar(150, 12, color.avatar).offset(x: 16, y: DayPlan.top(scale) + 28)
            if detail.strip(stage, isWhole: true) > 0 {
                ForEach(0..<3, id: \.self) { index in
                    let x = 16 + CGFloat(index) * ((plan.width - 2 * ScenePlan.margin - 27) / 3 + 13.5)
                    bar(56, 14, .soft).offset(x: x, y: plan.height + 19)
                    bar(min(100, (plan.width - 59) / 3), 12, .soft).offset(x: x, y: plan.height + 45)
                }
            }
            DayHeading(name: detail.person.name, header: detail.header, plan: plan, words: EmptyModifier())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(detail.person.name), \(detail.header.spoken), loading")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func bar(_ width: CGFloat, _ height: CGFloat, _ color: Color) -> some View {
        RoundedRectangle(cornerRadius: height / 2).fill(color).frame(width: width, height: height)
    }
}

/// A day without a ground: nothing was shared, it is private, or it couldn't be read.
private struct DayNote: View {
    let detail: DayDetail
    let stage: Stage
    let retry: () -> Void

    var body: some View {
        let plan = detail.plan, color = detail.person.color, hasFailed = detail.state == .failed
        // There is no ground to draw, so there is none: only sky, down to the button where there is one.
        let foot = hasFailed ? detail.note : stage.size.height
        ZStack(alignment: .topLeading) {
            Color.white
            color.sky.frame(height: foot)
            DayHeading(name: detail.person.name, header: detail.header, plan: plan, words: EmptyModifier())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([detail.person.name, detail.header.spoken].joined(separator: ", "))
                .accessibilityAddTraits(.isHeader)
            if hasFailed {
                PersonButton(title: "Try again", isMain: false, height: plan.button, action: retry)
                    .padding(.horizontal, ScenePlan.margin)
                    .offset(y: foot + 16)
            }
        }
    }
}
