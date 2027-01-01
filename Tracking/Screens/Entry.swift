import SwiftUI

/// The screens of getting in and of coming into a group. All of them are words on one sheet over the same map.
enum EntryStep: Hashable {
    /// Nobody knows yet whether someone is signed in.
    case waiting
    case email, mail, name
    /// In no group.
    case alone
    case create, join
    case invite(SharingGroup.ID, isNew: Bool)
    /// Whether the group may see you.
    case question(SharingGroup.ID, ShareQuestion.Reason)
    /// What iPhone is about to ask.
    case asks(SharingGroup.ID, ShareQuestion.Reason)

    /// What is missing before the map can open. Nil when nothing is.
    /// `hasTried` is whether the groups were asked for, `isLoaded` whether they are known.
    static func needed(_ phase: Account.Phase, form: AuthStep, name: String, hasTried: Bool, isLoaded: Bool, hasGroup: Bool) -> EntryStep? {
        switch phase {
        case .notSetUp: nil
        case .checking: .waiting
        case .signedOut: form == .code ? .mail : .email
        // Groups know the name too, so it is only asked for once they had a chance to say it.
        case .signedIn where name.isEmpty: hasTried ? .name : .waiting
        case .signedIn where isLoaded: hasGroup ? nil : .alone
        // Without a connection the map opens with what is on this iPhone.
        case .signedIn: hasTried ? nil : .waiting
        }
    }
}

/// Where someone is on the way in, and what they have typed.
@Observable @MainActor
final class Entry {
    /// Opened by a tap. It lies over whatever is needed, or over the app.
    private(set) var path: [EntryStep] = []
    /// 0 is open, 1 is out of sight below.
    private(set) var slide: CGFloat = 0
    private(set) var isLeaving = false
    @ObservationIgnored private var turn = 0

    var email = ""
    /// The link or the code from the email.
    var pasted = ""
    var name = ""
    var groupName = ""
    var isTrip = false
    var code = InviteCode()
    var caret = 0
    var answer: JoinAnswer?
    /// Stands under a field, and goes as soon as a letter changes.
    var problem: String?
    var isWorking = false
    /// Asked over the sheet, before something can't be taken back.
    var question: Question?
    /// The ring around your face, from open to closed.
    var ring: CGFloat = 0

    /// For a picture with the keyboard up.
    @ObservationIgnored var startsTyping = false

    init(path: [EntryStep] = []) { self.path = path }

    /// A code or a group that said no. Everything else can simply be sent again.
    var isRefused: Bool { if case .notAsked = answer { false } else { answer?.group == nil && answer != nil } }
    /// The way a page makes room for what went wrong. The code under the finger turns red first.
    var makesRoom: Animation { .easeOut(duration: 0.2).delay(isRefused ? 0.12 : 0) }

    var step: EntryStep? { path.last }
    /// Something of it still lies over the app.
    var isShown: Bool { !path.isEmpty }

    /// Comes up over the app.
    func open(_ step: EntryStep, calm: Bool) {
        turn += 1
        if !isShown {
            forget()
            slide = 1
        }
        isLeaving = false
        path = [step]
        // Starts only once it is there, or there would be nothing to see of the way.
        Task { withAnimation(calm ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1)) { slide = 0 } }
    }

    /// The next one, with a way back.
    func go(to step: EntryStep) {
        problem = nil
        path.append(step)
    }

    /// The next one, with what came before it done.
    func goOn(to step: EntryStep) {
        problem = nil
        path = [step]
    }

    /// `isNeeded` is whether something lies under it that has to be answered too.
    func back(isNeeded: Bool, calm: Bool) {
        problem = nil
        answer = nil
        if path.count > 1 { path.removeLast() } else if isNeeded { path = [] } else { leave(calm: calm) }
    }

    func leave(calm: Bool) {
        guard isShown, !isLeaving else { return }
        isLeaving = true
        turn += 1
        let turn = turn
        withAnimation(calm ? .easeOut(duration: 0.2) : .easeIn(duration: 0.3), completionCriteria: .logicallyComplete) { slide = 1 } completion: { [weak self] in
            guard let self, self.turn == turn else { return }
            // It stays out of sight, or what is on its way out would come back for a moment.
            path = []
            isLeaving = false
            forget()
        }
    }

    /// For another person on the same iPhone.
    func startOver(isIn: Bool) {
        turn += 1
        path = []
        slide = 0
        isLeaving = false
        (email, name) = ("", "")
        // What has just let someone in stays in its field until the page is gone.
        if !isIn { pasted = "" }
        forget()
    }

    private func forget() {
        (groupName, isTrip, code, caret, answer) = ("", false, InviteCode(), 0, nil)
        (problem, isWorking, question, ring) = (nil, false, nil, 0)
    }
}

/// What the screens need from the app around them.
@MainActor
struct EntryWorld {
    let account: Account?
    let sharing: YourSharing
    /// Opens the app on a group. The flag is whether iPhone's second question and the recording go on there.
    let finish: (SharingGroup.ID, Bool) -> Void

    var people: any PeopleSource { sharing.people }
    var tracker: TrackingService { sharing.tracker }

    func group(_ id: SharingGroup.ID) -> SharingGroup? { people.groups.first { $0.id == id } }

    /// Nil when this group has had its answer.
    func question(_ id: SharingGroup.ID, _ reason: ShareQuestion.Reason) -> ShareQuestion? {
        group(id).flatMap { ShareQuestion($0, after: reason, people: people, account: key) }
    }

    /// Remembers that it was asked, whatever the answer.
    func answered(_ id: SharingGroup.ID) { SharesAsked.add(id, for: key) }

    private var key: String { people.account?.email ?? "" }
}

extension EntryWorld {
    /// Someone just came into a group. Either it asks whether it may see them, or it opens.
    func enter(_ id: SharingGroup.ID, _ reason: ShareQuestion.Reason, _ entry: Entry) {
        if question(id, reason) == nil { finish(id, false) } else { entry.goOn(to: .question(id, reason)) }
    }
}

/// Waits until the app has had nothing else to do for a moment, or for two seconds.
@MainActor
private func breath() async {
    let clock = ContinuousClock(), end = clock.now + .seconds(2)
    var calm = 0
    while calm < 3, clock.now < end {
        let start = clock.now
        try? await Task.sleep(for: .milliseconds(25))
        calm = clock.now - start < .milliseconds(60) ? calm + 1 : 0
    }
}

/// Everything from the first launch to the map. The map itself is built as soon as nothing is missing anymore.
struct EntryRoot: View {
    let tracker: TrackingService
    let activities: Activities
    let account: Account
    let isLoaded: Bool
    let hasTried: Bool
    @State var entry = Entry()
    /// Where the map opens, and whether the recording starts there.
    @State private var opened: (group: SharingGroup.ID, starts: Bool)?
    @State private var settings = SheetSlide()
    @State private var settingsPath: [Route] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var people: any PeopleSource { activities.people }
    private var sharing: YourSharing { YourSharing(tracker: tracker, activities: activities) }

    private var needed: EntryStep? {
        EntryStep.needed(account.phase, form: account.form.step, name: people.account?.name ?? "", hasTried: hasTried, isLoaded: isLoaded, hasGroup: !people.groups.isEmpty)
    }

    var body: some View {
        let needed = needed
        ZStack {
            if needed == nil, entry.step == nil || opened != nil {
                MapHome(tracker: tracker, activities: activities, groupID: opened?.group, starts: opened?.starts ?? false).id(account.identity?.id)
            }
            if let step = entry.step ?? needed {
                EntryView(step: step, isNeeded: needed != nil, entry: entry, world: world) {
                    settingsPath = [.settings(.account)]
                    settings.open(calm: reduceMotion)
                }
                .accessibilityHidden(settings.isShown)
                .overlay {
                    if settings.isShown {
                        SettingsSheet(slide: settings, path: $settingsPath, sharing: sharing, group: MapHome.alone,
                                      you: Person(id: Activities.you, name: "You", isYou: true, ownName: people.account?.name, sharing: .waiting, look: PersonColor.yours))
                    }
                }
                .environment(\.openRoute) { route in
                    guard case .entry(let step) = route else { return }
                    settings.close()
                    entry.go(to: step)
                }
                .environment(\.showGroup) { _ in settings.close() }
                .environment(\.startRecording) { Task { await tracker.start() } }
                .preferredColorScheme(settings.isOpen ? .dark : .light)
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .animation(.easeOut(duration: 0.25), value: entry.step == nil && needed == nil)
        .onChange(of: account.identity?.id) { _, id in
            entry.startOver(isIn: id != nil)
            opened = nil
        }
    }

    private var world: EntryWorld {
        EntryWorld(account: account, sharing: sharing) { group, starts in
            opened = (group, starts)
            // The map under it is built first, or the sheet would stand still on its way down.
            Task {
                await breath()
                entry.leave(calm: reduceMotion)
            }
        }
    }
}
