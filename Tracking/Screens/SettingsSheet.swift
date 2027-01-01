import SwiftUI
import UIKit

/// A page in settings. Groups go by their id, because what is known about one changes while its page is open.
enum SettingsPage: Hashable {
    case sharing(SharingGroup.ID), history(SharingGroup.ID), group(SharingGroup.ID), members(SharingGroup.ID)
    case account, name, access
}

/// Where the sheet is on its way up or down. A finger can take hold of it at any point.
@Observable @MainActor
final class SheetSlide {
    private(set) var isShown = false
    /// From the start of the way up to the start of the way down.
    private(set) var isOpen = false
    /// 0 is out of sight below, 1 is open.
    fileprivate(set) var progress: CGFloat = 0
    @ObservationIgnored fileprivate var live: CGFloat = 0
    @ObservationIgnored private var hold: CGFloat?
    @ObservationIgnored private var turn = 0
    private var isCalm = false

    init(isShown: Bool = false) {
        self.isShown = isShown
        isOpen = isShown
        progress = isShown ? 1 : 0
        live = progress
    }

    func open(calm: Bool) {
        isCalm = calm
        isShown = true
    }

    fileprivate func rise() {
        turn += 1
        isOpen = true
        withAnimation(isCalm ? .easeOut(duration: 0.2) : .spring(duration: 0.38, bounce: 0)) { progress = 1 }
    }

    /// `speed` is in heights per second.
    func close(speed: CGFloat = 0) {
        guard isShown else { return }
        turn += 1
        isOpen = false
        let turn = turn
        // Starts as fast as the finger was.
        let motion: Animation = isCalm ? .easeOut(duration: 0.2)
            : speed > 0.5 ? .interpolatingSpring(duration: 0.35, bounce: 0.14, initialVelocity: min(8, speed / max(0.1, live))) : .spring(duration: 0.3, bounce: 0)
        withAnimation(motion, completionCriteria: .logicallyComplete) { progress = 0 } completion: { [weak self] in
            guard let self, self.turn == turn else { return }
            isShown = false
        }
    }

    fileprivate func pull(_ move: CGFloat, height: CGFloat) {
        if hold == nil { hold = live; turn += 1 }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { progress = min(1, max(0, (hold ?? 1) - move / height)) }
    }

    fileprivate func letGo(speed: CGFloat, height: CGFloat) {
        guard hold != nil else { return }
        hold = nil
        if speed > 900 || (progress < 0.75 && speed > -200) { close(speed: speed / height) } else { rise() }
    }

    /// The sheet and how dark the map behind it is, for every step on the way.
    fileprivate struct Place: ViewModifier, Animatable {
        var progress: CGFloat
        let slide: SheetSlide
        let height: CGFloat
        let fades: Bool

        nonisolated var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        func body(content: Content) -> some View {
            let _ = slide.live = progress
            content.modifier(Lower(by: fades ? 0 : (1 - progress) * height).ignoredByLayout()).opacity(fades ? progress : 1)
                .background { Color(hex: 0x46485C).opacity(0.62 * progress).ignoresSafeArea().contentShape(.rect).onTapGesture { slide.close() }.accessibilityHidden(true) }
        }
    }

    /// Moves only the picture. To the layout the pages never leave their place: near the top of the screen
    /// a navigation stack would stretch to the very edge, and its words would get there before the sheet does.
    private struct Lower: GeometryEffect {
        let by: CGFloat

        nonisolated func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 0, y: by)) }
    }

    fileprivate var fades: Bool { isCalm }
}

/// Settings, over everything. The map stays as it is behind them.
struct SettingsSheet: View {
    let slide: SheetSlide
    @Binding var path: [Route]
    let sharing: YourSharing
    let group: SharingGroup
    /// The newest one of yours, for the picture of what others see.
    let you: Person
    @State private var question: Question?
    @Environment(\.openRoute) private var openOver

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let screen = proxy.size.height + insets.top + insets.bottom
            let top = max(20, insets.top), height = screen - top
            NavigationStack(path: $path) {
                SettingsHome(sharing: sharing, group: group, isFront: path.isEmpty) { slide.close() }
                    .navigationDestination(for: Route.self) { destination($0) }
            }
            .environment(\.openRoute) { route in
                // Groups are made and joined over settings, not in them.
                if case .entry = route { openOver(route) } else { path.append(route) }
            }
            .environment(\.ask) { question = $0 }
            .environment(\.settingsTop, top)
            .environment(\.settingsBottom, max(20, insets.bottom))
            // The pages fill the whole screen and only the sheet's part of them shows, so that they stay put while it slides.
            .frame(height: screen)
            .overlay(alignment: .top) { Capsule().fill(Color(hex: 0xD3D5DE)).frame(width: 36, height: 5).padding(.top, top + 7).allowsHitTesting(false) }
            .background(.white)
            .clipShape(Edge(top: top))
            .overlay(alignment: .top) { Color.clear.contentShape(.rect).frame(height: top).onTapGesture { slide.close() }.accessibilityHidden(true) }
            .gesture(SheetPull { slide.pull($0, height: height) } ended: { slide.letGo(speed: $0, height: height) })
            .modifier(SheetSlide.Place(progress: slide.progress, slide: slide, height: height, fades: slide.fades))
            .ignoresSafeArea()
            .overlay { QuestionCard.Place(question: $question) }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { if path.isEmpty { slide.close() } else { path.removeLast() } }
        .onAppear { slide.rise() }
        .sensoryFeedback(.impact(weight: .light), trigger: slide.isShown, condition: { _, shown in shown })
        .task { await sharing.people.lookAround() }
    }

    private struct Edge: Shape {
        let top: CGFloat

        nonisolated func path(in rect: CGRect) -> Path {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                .path(in: CGRect(x: rect.minX, y: rect.minY + top, width: rect.width, height: rect.height - top))
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .settings(let page):
            switch page {
            case .sharing(let id): LocationSharingPage(sharing: sharing, group: sharing.group(id, or: group), you: you, isFront: path.last == route)
            case .history(let id): HistoryPage(sharing: sharing, group: sharing.group(id, or: group), you: you)
            case .group(let id): GroupSettingsPage(sharing: sharing, group: sharing.group(id, or: group))
            case .members(let id): MembersPage(sharing: sharing, group: sharing.group(id, or: group))
            case .account: AccountPage(people: sharing.people)
            case .name: NameSettingsPage(people: sharing.people)
            case .access: AccessPage(sharing: sharing)
            }
        default: EmptyView()
        }
    }
}

extension EnvironmentValues {
    /// Asks something that can't be taken back, in a card at the bottom of the screen.
    @Entry var ask: @MainActor (Question) -> Void = { _ in }
    /// How far below the top of the screen the sheet begins.
    @Entry var settingsTop: CGFloat = 62
    /// What the home indicator needs at the end of a page in settings.
    @Entry var settingsBottom: CGFloat = 34
}

/// Your sharing with all your groups together, and what iPhone lets Keepsake know.
@MainActor
struct YourSharing {
    let tracker: TrackingService
    let activities: Activities
    var people: any PeopleSource { activities.people }

    func group(_ id: SharingGroup.ID, or other: SharingGroup) -> SharingGroup { people.groups.first { $0.id == id } ?? other }

    var access: Reach.Access {
        if Demo.isOn { return Demo.access }
        return switch tracker.permission {
        case .always: .always
        case .whileInUse: .whileOpen
        case .notDetermined, .denied, .restricted: .off
        }
    }

    var isPrecise: Bool { Demo.isOn ? Demo.isPrecise : tracker.precise }
    /// iOS asks by itself only once. After that only the Settings app can change the answer.
    var canStillAsk: Bool { Demo.isOn ? Demo.canStillAsk : tracker.permission == .notDetermined }

    /// Nobody gets a place from an iPhone that doesn't record, whatever you chose for each group.
    private var isRecording: Bool { Demo.isOn || tracker.state != .off }

    func isOn(_ group: SharingGroup.ID) -> Bool { isRecording && people.isSharing(with: group) }

    var reach: Reach {
        Reach(groups: people.groups.map { group in
            Reach.Group(name: group.name, isSharing: isOn(group.id), historyDays: group.historyDays,
                        others: people.knows(group.id) ? people.people(in: group.id).map(\.id) : nil, memberCount: group.memberCount)
        }, access: access)
    }

    /// Everyone who can see you live, each person once, in the order of the groups.
    var watchers: [Person] {
        guard access != .off else { return [] }
        var seen: Set<Person.ID> = []
        return people.groups.filter { isOn($0.id) }.flatMap { people.people(in: $0.id) }.filter { seen.insert($0.id).inserted }
    }

    func reach(of group: SharingGroup) -> Int { max(0, people.knows(group.id) ? people.people(in: group.id).count : group.memberCount - 1) }

    /// The value behind "Location sharing".
    func value(_ group: SharingGroup.ID) -> SettingsValue {
        switch access {
        case _ where !isOn(group): SettingsValue("Paused")
        case .always: SettingsValue("Sharing", .teal)
        case .whileOpen: SettingsValue("Only while open", .warning)
        case .off: SettingsValue("Needs access", .warning)
        }
    }

    var accessValue: SettingsValue {
        switch access {
        case .always: isPrecise ? SettingsValue("Always") : SettingsValue("Not precise", .warning)
        case .whileOpen: SettingsValue("While Using", .warning)
        case .off: SettingsValue("Off", .warning)
        }
    }
}

/// A finger that pulls the sheet down. A list under it only gives way once it is at its own top.
private struct SheetPull: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void
    let ended: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var list: UIScrollView?
        /// Where the finger was when the sheet started to follow it.
        var start: CGFloat?

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let speed = pan.velocity(in: view)
            guard speed.y > abs(speed.x) else { return false }
            var hit = view.hitTest(pan.location(in: view), with: nil)
            list = nil
            while let next = hit, next !== view {
                if let scroll = next as? UIScrollView, scroll.isScrollEnabled, scroll.contentSize.width <= scroll.bounds.width + 1 { list = scroll; break }
                hit = next.superview
            }
            start = nil
            return true
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let own = context.coordinator, window = pan.view?.window
        let y = pan.location(in: window).y
        switch pan.state {
        case .began, .changed:
            if own.start == nil {
                // Still the list's turn.
                if let list = own.list, list.contentOffset.y > -list.adjustedContentInset.top + 0.5 { return }
                own.start = y
            }
            guard let start = own.start else { return }
            if let list = own.list, y > start { list.contentOffset.y = -list.adjustedContentInset.top }
            moved(max(0, y - start))
        case .ended: if own.start != nil { ended(pan.velocity(in: window).y) }
        case .cancelled, .failed: if own.start != nil { ended(0) }
        default: break
        }
    }
}
