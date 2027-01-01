import SwiftUI
import UIKit

/// The map, your face on the edge of the sheet, and the sheet with the page of one step.
/// Between two steps only the sheet's height and its words change.
struct EntryView: View {
    let step: EntryStep
    /// Whether the app can't open without it, so that there is no way out but through it.
    let isNeeded: Bool
    let entry: Entry
    let world: EntryWorld
    /// Opens the page about the account.
    let openAccount: () -> Void
    @State private var keyboard: CGFloat = 0
    @State private var height: CGFloat = 0
    /// Loading has taken long enough to say so.
    @State private var isLate = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let size = CGSize(width: proxy.size.width, height: proxy.size.height + insets.top + insets.bottom)
            screen(EntryStage(size: size, top: max(20, insets.top), bottom: insets.bottom, keyboard: keyboard))
                .frame(width: size.width, height: size.height)
                .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
        .environment(\.colorScheme, .light)
        .environment(\.largestText, 2.2)
        .overlay { QuestionCard.Place(question: Bindable(entry).question) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { follow($0) }
        .task(id: step == .waiting) {
            isLate = false
            guard step == .waiting else { return }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { isLate = true }
        }
    }

    /// The sheet stands on the keyboard, on the keyboard's own curve.
    private func follow(_ note: Notification) {
        guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let height = max(0, UIScreen.main.bounds.height - end.minY)
        guard height != keyboard else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .interpolatingSpring(mass: 3, stiffness: 1000, damping: 500)) { keyboard = height }
    }

    /// What the app can't open without never slides away.
    private var slide: CGFloat { isNeeded ? 0 : entry.slide }

    private var hasSheet: Bool { step != .waiting || isLate }

    private func screen(_ stage: EntryStage) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                if step == .waiting { Waiting(isLate: isLate) } else {
                    EntryMap(stage: stage, hasExamples: step == .email, people: neighbours, edge: edge(stage))
                        .contentShape(.rect)
                        .onTapGesture { if [.email, .mail, .create].contains(step) { putKeyboardAway() } }
                }
            }
            .opacity(1 - slide)
            button.padding(.leading, 16).padding(.top, stage.button).opacity(1 - slide)
            if hasSheet {
                VStack(spacing: 0) {
                    Spacer(minLength: stage.top + 16)
                    sheet(stage)
                }
                .padding(.bottom, stage.foot)
                .frame(width: stage.width, height: stage.size.height)
                .offset(y: reduceMotion ? 0 : slide * (height + stage.foot + 90))
                .opacity(reduceMotion ? 1 - slide : 1)
                .zIndex(1)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1), value: step)
        .animation(.easeOut(duration: 0.2), value: isLate)
    }

    private func putKeyboardAway() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }

    // MARK: Above the sheet

    /// Nobody knows where the sheet begins before it was measured.
    private func edge(_ stage: EntryStage) -> CGFloat { height > 0 ? stage.size.height - stage.foot - height : 0 }

    /// The people of the group you have just joined, as far as they share.
    private var neighbours: [Person] {
        switch step {
        case .question(let id, .joined), .asks(let id, .joined): world.people.people(in: id).filter { $0.position != nil }
        default: []
        }
    }

    @ViewBuilder private var button: some View {
        switch step {
        case .waiting, .email, .question, .asks: EmptyView()
        case .mail:
            MapButton(icon: "entry.back", label: "Back") {
                entry.problem = nil
                entry.email = world.account?.form.email ?? entry.email
                world.account?.useAnotherEmail()
            }
        case .name: MapButton(icon: "entry.back", label: "Back", action: askForAnotherEmail)
        case .alone where isNeeded: MapButton(icon: "entry.account", label: "Account", action: openAccount)
        case .alone: MapButton(icon: "entry.close", label: "Close") { entry.leave(calm: reduceMotion) }
        case .create, .join:
            MapButton(icon: "entry.back", label: "Back") {
                if entry.path.count < 2, !isNeeded { putKeyboardAway() }
                entry.back(isNeeded: isNeeded, calm: reduceMotion)
            }
        case .invite(let id, let isNew):
            MapButton(icon: "entry.close", label: "Close") { if isNew { world.enter(id, .made, entry) } else { entry.leave(calm: reduceMotion) } }
        }
    }

    private func askForAnotherEmail() {
        putKeyboardAway()
        entry.question = Question(title: "Start again with another email?", text: "", no: "Cancel", yes: "Start again") { try await world.people.signOut() }
    }

    // MARK: The sheet

    private func sheet(_ stage: EntryStage) -> some View {
        ZStack(alignment: .top) {
            page(stage).id(step).transition(turn)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .padding(.bottom, 16)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .clipShape(SheetEdge())
        .background { SheetEdge().fill(.white).shadow(color: .ink.opacity(0.12), radius: 8, y: -2) }
        .background(alignment: .topLeading) { standing(stage) }
        // The sheet grows together with the words on it, or its edge would be there before them.
        .animation(reduceMotion ? .easeOut(duration: 0.2) : entry.makesRoom, value: trouble)
        .accessibilityElement(children: .contain)
    }

    /// Whatever a page has to say about what went wrong.
    private var trouble: String { [entry.problem, entry.answer?.sentence(), world.account?.form.errorMessage].compactMap { $0 }.joined() }

    /// The old words go first, and the new ones come up a little.
    private var turn: AnyTransition {
        if reduceMotion { return .opacity.animation(.easeOut(duration: 0.2)) }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)).animation(.easeOut(duration: 0.2).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.12)))
    }

    /// Who stands on the edge: you, once you have a name, and room for others while there are none.
    private func standing(_ stage: EntryStage) -> some View {
        let likeness = likeness, isOpen = switch step { case .question, .asks: true; default: false }
        let hasRoom = switch step { case .alone, .question(_, .made): true; default: false }
        // Clear of the clock and of the round button.
        let top: CGFloat = switch step { case .question, .asks: stage.top + 8; default: stage.button + Stage.control + 8 }
        let fits = height == 0 || edge(stage) - 84 >= top
        return ZStack(alignment: .topLeading) {
            if hasRoom, fits { HStack(spacing: 12) { OpenPlace(); OpenPlace() }.padding(.leading, 96).transition(.opacity) }
            if let likeness, fits {
                EntryFace(likeness: likeness, isOpen: isOpen, closed: entry.ring)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            }
        }
        .offset(x: 16, y: -84)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.86), value: likeness == nil)
        .animation(.easeOut(duration: 0.2), value: hasRoom)
        .animation(.easeOut(duration: 0.2), value: fits)
        .animation(.easeOut(duration: 0.2), value: isOpen)
        .sensoryFeedback(.impact(weight: .light), trigger: likeness == nil) { _, isGone in !isGone && step == .name }
    }

    private var likeness: Likeness? {
        let name: String = switch step {
        case .waiting, .email, .mail: ""
        case .name: entry.name
        default: world.people.account?.name ?? ""
        }
        return name.contains { !$0.isWhitespace } ? Likeness(name, look: PersonColor.yours) : nil
    }

    @ViewBuilder private func page(_ stage: EntryStage) -> some View {
        switch step {
        case .waiting: LatePage(stage: stage, people: world.people)
        case .email: if let account = world.account { EmailPage(stage: stage, entry: entry, account: account) }
        case .mail: if let account = world.account { MailPage(stage: stage, entry: entry, account: account) }
        case .name: NamePage(stage: stage, entry: entry, people: world.people)
        case .alone: AlonePage(stage: stage, entry: entry)
        case .create: CreatePage(stage: stage, entry: entry, people: world.people)
        case .join: JoinPage(stage: stage, entry: entry, world: world)
        case .invite(let id, _): InvitePage(stage: stage, entry: entry, people: world.people, group: id, name: world.group(id)?.name ?? "your group")
        case .question(let id, let reason): QuestionPage(stage: stage, entry: entry, world: world, group: id, reason: reason)
        case .asks(let id, _): AsksPage(stage: stage, entry: entry, world: world, group: id)
        }
    }
}

/// Plain ground while nobody knows yet who is here. Most of the time it is gone before there is anything to see.
private struct Waiting: View {
    let isLate: Bool
    @State private var isSlow = false

    var body: some View {
        Color(hex: 0xF9F8F3)
            .overlay { if isSlow, !isLate { ProgressView().tint(.second).accessibilityLabel("Loading your account") } }
            .task {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { isSlow = true }
            }
    }
}
