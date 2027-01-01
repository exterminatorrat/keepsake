import SwiftUI
import UIKit

private extension Color {
    static let sky = Color(hex: 0xE8F4F6)
    /// Your own ground, and the line on it.
    static let land = PersonColor.all[PersonColor.yours].mid
    static let edge = PersonColor.all[PersonColor.yours].ink
}

@MainActor private func refuse() { UINotificationFeedbackGenerator().notificationOccurred(.error) }

/// Sky down to a line, and ground under it. What stands on the line has its feet on the upper edge of it.
private struct Ground: View {
    let line: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.sky.frame(height: line)
            Color.land
        }
        .overlay(alignment: .top) { Color.edge.frame(height: 2.5).offset(y: line - 1.25) }
        .accessibilityHidden(true)
    }
}

// MARK: Sign in

struct EmailPage: View {
    let stage: EntryStage
    let entry: Entry
    let account: Account
    @FocusState private var isFocused: Bool

    /// The sentence makes room for the map while someone types on a small phone.
    private var isTight: Bool { stage.isTyping && stage.size.height - stage.keyboard - 334 < 106 }
    private var problem: String? { entry.problem ?? SignInWords.sentence(account.form.errorMessage) }

    var body: some View {
        EntryPage(stage: stage, gap: problem == nil ? 12 : 8) {
            VStack(spacing: 0) {
                scene
                EntryField(hint: "Your email", text: Binding { entry.email } set: { typed($0) }, isWrong: problem != nil, wraps: true, isFocused: $isFocused)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit { send() }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
            }
        } buttons: {
            VStack(spacing: 8) {
                if let problem { EntryError(text: problem).transition(.opacity) }
                EntryButton(title: "Email me a link", isWorking: account.form.isWorking, action: send)
            }
        }
        .animation(.easeOut(duration: 0.2), value: problem)
        .animation(.easeOut(duration: 0.2), value: isTight)
        .onAppear { if entry.startsTyping { isFocused = true } }
    }

    private var scene: some View {
        ZStack(alignment: .topLeading) {
            Ground(line: 98)
            WideWord("Keepsake").fill(Color.ink).frame(width: stage.width - 32, height: 20).offset(x: 16, y: 96.75 - 20)
                .accessibilityElement().accessibilityLabel("Keepsake").accessibilityAddTraits(.isHeader)
            if isTight { Color.clear.frame(height: 122) } else {
                Text("For family and friends who choose to see where each other are.").inter(17, 400, line: 24, wraps: true)
                    .padding(EdgeInsets(top: 122, leading: 16, bottom: 14, trailing: 16))
                    .transition(.opacity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func typed(_ text: String) {
        guard text != entry.email else { return }
        entry.email = text
        entry.problem = nil
        account.forgetProblem()
    }

    private func send() {
        guard !account.form.isWorking else { return }
        if let slip = EmailSlip(entry.email) {
            entry.problem = slip.sentence
            isFocused = true
            return refuse()
        }
        Task {
            await account.sendCode(to: entry.email)
            if account.form.errorMessage != nil {
                refuse()
                if account.form.step == .email { isFocused = true }
            }
        }
    }
}

// MARK: Check your email

struct MailPage: View {
    let stage: EntryStage
    let entry: Entry
    let account: Account
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    @FocusState private var isFocused: Bool

    private var problem: String? { entry.problem ?? SignInWords.sentence(account.form.errorMessage) }

    var body: some View {
        // One that fits goes to the next line whole. A longer one breaks before its "@".
        let isLong = (account.form.email as NSString).size(withAttributes: [.font: Inter.font(17 * min(2.2, scale), 600)]).width > stage.width - 32
        let email = isLong ? SettingsHome.breaking(account.form.email) : account.form.email
        EntryPage(stage: stage, gap: problem == nil ? 12 : 8) {
            VStack(alignment: .leading, spacing: 0) {
                EntryTitle(text: "Check your email")
                EntryWords("Open the link we sent to \(email) on this iPhone.", bold: email).padding(.top, 6)
                EntryField(hint: "Or paste the link or code", text: Binding { entry.pasted } set: { typed($0) }, isWrong: problem != nil, isFocused: $isFocused) {
                    PasteKey { paste($0) }.padding(.vertical, -4)
                }
                .keyboardType(.asciiCapable)
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { check(entry.pasted) }
                .padding(.horizontal, 16)
                .padding(.top, 20)
            }
        } buttons: {
            VStack(spacing: 12) {
                if let problem { EntryError(text: problem).transition(.opacity) }
                if problem == SignInWords.linkTooOld { EntryButton(title: "Send a new email", isWorking: account.form.isWorking, action: send) } else { again }
            }
        }
        .animation(.easeOut(duration: 0.2), value: problem)
    }

    /// Counts the minute down. A screen reader only hears it when it is asked for.
    private var again: some View {
        let wait = ResendWait(end: account.form.resendAvailableAt)
        return TimelineView(.periodic(from: .now, by: 1)) { time in
            let isOver = wait.isOver(now: time.date)
            Button { send() } label: {
                EntryLabel(title: wait.title(now: time.date), look: isOver ? .second : .wait, isWorking: account.form.isWorking).monospacedDigit()
            }
            .buttonStyle(PressStyle())
            .disabled(!isOver || account.form.isWorking)
            .accessibilityLabel(wait.spoken(now: time.date))
        }
    }

    private func typed(_ text: String) {
        guard text != entry.pasted else { return }
        entry.pasted = text
        entry.problem = nil
        account.forgetProblem()
    }

    private func paste(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines), code = text.filter { !$0.isWhitespace }
        guard text.contains("://") || (6...10).contains(code.count) && code.allSatisfy(\.isNumber) else {
            entry.problem = SignInWords.nothingCopied
            return refuse()
        }
        entry.pasted = text
        check(text)
    }

    private func check(_ text: String) {
        entry.problem = nil
        Task {
            await account.check(text)
            if account.form.errorMessage != nil { refuse() }
        }
    }

    private func send() {
        entry.problem = nil
        isFocused = false
        Task {
            await account.sendCode(to: account.form.email)
            if account.form.errorMessage == nil { entry.pasted = "" } else { refuse() }
        }
    }
}

/// The account couldn't be read for a while.
struct LatePage: View {
    let stage: EntryStage
    let people: any PeopleSource
    @State private var isTrying = false

    var body: some View {
        EntryPage(stage: stage, gap: 20) {
            VStack(alignment: .leading, spacing: 0) {
                EntryTitle(text: "Couldn’t load your account")
                EntryWords("Please try again.").padding(.top, 6)
            }
        } buttons: {
            EntryButton(title: "Try again", isWorking: isTrying) {
                isTrying = true
                Task {
                    await people.refresh()
                    isTrying = false
                }
            }
        }
    }
}

// MARK: Name

struct NamePage: View {
    let stage: EntryStage
    let entry: Entry
    let people: any PeopleSource
    @FocusState private var isFocused: Bool

    var body: some View {
        EntryPage(stage: stage, gap: entry.problem == nil ? 12 : 8) {
            VStack(alignment: .leading, spacing: 0) {
                EntryTitle(text: "What do people call you?", takesFocus: false)
                EntryWords("Your groups see this name and this face.").padding(.top, 6)
                EntryField(hint: "Your name", text: Binding { entry.name } set: { typed($0) }, isWrong: entry.problem != nil, isFocused: $isFocused)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.continue)
                    .onSubmit { save() }
                    .padding(.horizontal, 16)
                    .padding(.top, 20)
            }
        } buttons: {
            VStack(spacing: 8) {
                if let problem = entry.problem { EntryError(text: problem).transition(.opacity) }
                EntryButton(title: "Continue", isWorking: entry.isWorking, action: save)
            }
        }
        .animation(.easeOut(duration: 0.2), value: entry.problem)
        .onAppear { isFocused = true }
        // The keyboard makes room for a question, and comes back after it.
        .onChange(of: entry.question == nil) { _, isGone in if isGone { isFocused = true } }
    }

    private func typed(_ text: String) {
        guard text != entry.name else { return }
        entry.name = String(text.prefix(30))
        entry.problem = nil
    }

    private func save() {
        guard !entry.isWorking else { return }
        guard let name = Account.cleanName(entry.name) else {
            entry.problem = entry.name.allSatisfy(\.isWhitespace) ? "Type a name first." : "This name is too long."
            isFocused = true
            return refuse()
        }
        entry.isWorking = true
        Task {
            do { try await people.rename(name) } catch {
                entry.problem = GroupProblem(any: error).message
                refuse()
            }
            entry.isWorking = false
        }
    }
}

// MARK: Just you

struct AlonePage: View {
    let stage: EntryStage
    let entry: Entry

    var body: some View {
        EntryPage(stage: stage, gap: 20) {
            VStack(alignment: .leading, spacing: 0) {
                EntryTitle(text: "It’s just you so far")
                EntryWords("Create a group, or join one with a code.").padding(.top, 6)
            }
        } buttons: {
            EntryButton(title: "Create a group") { entry.go(to: .create) }
            EntryButton(title: "Join with a code", look: .second) { entry.go(to: .join) }
        }
    }
}

// MARK: Create

struct CreatePage: View {
    let stage: EntryStage
    let entry: Entry
    let people: any PeopleSource
    @FocusState private var isFocused: Bool

    var body: some View {
        // With the keyboard there is no room for the two lines.
        let isTyping = stage.isTyping
        EntryPage(stage: stage, gap: isTyping ? 12 : 0) {
            VStack(alignment: .leading, spacing: 0) {
                EntryTitle(text: "Name your group")
                VStack(spacing: 8) {
                    EntryField(hint: "Family", text: Binding { entry.groupName } set: { typed($0) }, isWrong: entry.problem != nil, isFocused: $isFocused)
                        .textInputAutocapitalization(.words)
                        // A name is not a mistake. Without suggestions the keyboard also leaves room for your face.
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                    if let problem = entry.problem { EntryError(text: problem).transition(.opacity) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, entry.problem == nil ? 12 : 4)
                VStack(spacing: 0) {
                    choice("Stays", "For family and friends. It has no end.", isOn: !entry.isTrip, top: isTyping ? 7 : 6, bottom: isTyping ? 7 : 8) {
                        EndlessLine(isOn: !entry.isTrip).frame(height: 37)
                    }
                    Color.hairline.frame(height: 1).padding(.horizontal, 16).padding(.bottom, -1).zIndex(1)
                    choice("Trip", "Until you end it. Sharing in it stops then.", isOn: entry.isTrip, top: isTyping ? 8 : 17, bottom: isTyping ? 6 : 4) {
                        TripLine(isOn: entry.isTrip, width: stage.width).frame(height: 48)
                    }
                }
                .accessibilityElement(children: .contain)
            }
        } buttons: {
            EntryButton(title: "Create group", isWorking: entry.isWorking, action: create)
        }
        .animation(.easeOut(duration: 0.2), value: entry.problem)
        .sensoryFeedback(.selection, trigger: entry.isTrip)
        .onAppear { if entry.startsTyping { isFocused = true } }
    }

    /// The whole row is the button, with its line.
    private func choice<Line: View>(_ title: String, _ words: String, isOn: Bool, top: CGFloat, bottom: CGFloat, @ViewBuilder line: () -> Line) -> some View {
        let isTyping = stage.isTyping, isTrip = title == "Trip"
        return Button { withAnimation(.easeOut(duration: 0.2)) { entry.isTrip = isTrip } } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).inter(17, 600, line: 22)
                        Text(words).inter(15, 400, .second, line: 20, wraps: true).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Mark(isOn: isOn)
                }
                .padding(.horizontal, 16)
                .padding(.top, top)
                .padding(.bottom, bottom)
                line().frame(height: isTyping ? 0 : nil, alignment: .top).opacity(isTyping ? 0 : 1)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(words)")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    private func typed(_ text: String) {
        guard text != entry.groupName else { return }
        // One line, and as long as the server takes.
        entry.groupName = String(text.prefix(40))
        entry.problem = nil
    }

    private func create() {
        guard let name = Account.cleanName(entry.groupName) else {
            entry.problem = "Name it first, like Family."
            isFocused = true
            return refuse()
        }
        isFocused = false
        entry.isWorking = true
        Task {
            do {
                let id = try await people.create(name, isTrip: entry.isTrip)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                entry.goOn(to: .invite(id, isNew: true))
            } catch {
                entry.problem = GroupProblem(any: error).message
                refuse()
            }
            entry.isWorking = false
        }
    }

    private struct Mark: View {
        let isOn: Bool

        var body: some View {
            ZStack {
                Circle().inset(by: 1).stroke(Color(hex: 0x8D90A0), lineWidth: 2).opacity(isOn ? 0 : 1)
                ZStack {
                    Circle().fill(Color.teal)
                    Path(outline: "M7 12.4L10.4 15.8L17 8.8").stroke(.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                }
                .opacity(isOn ? 1 : 0)
            }
            .frame(width: 24, height: 24)
        }
    }
}

/// A day that goes on over both edges of the phone.
private struct EndlessLine: View {
    let isOn: Bool

    var body: some View {
        let color: Color = isOn ? .edge : .land
        ZStack {
            Sketch(outline: "M-4 18H92M134 6H236M280 12H406").pen(color)
            Sketch(outline: "M92 18C110 18 116 6 134 6").pen(color, 5, [0.1, 7.5])
            Sketch(outline: "M236 6C254 6 262 12 280 12").pen(color, 5.5)
        }
        .accessibilityHidden(true)
    }
}

/// A day with a start and an end.
private struct TripLine: View {
    let isOn: Bool
    let width: CGFloat

    var body: some View {
        let color: Color = isOn ? .edge : .land
        ZStack(alignment: .topLeading) {
            Sketch(outline: "M78 5H160M200 14H300M344 6H374", top: 3).pen(color)
            Sketch(outline: "M30 18C50 18 56 5 78 5", top: 3).pen(color, 5.5)
            Sketch(outline: "M160 5C176 5 184 14 200 14", top: 3).pen(color, 5, [0.1, 7.5])
            Sketch(outline: "M304 13.8C320 13 328 6 344 6", top: 3).pen(color, 5, [8, 8.5])
            ForEach([CGPoint(x: 23, y: 18), CGPoint(x: 379, y: 6)], id: \.x) { end in
                Circle().fill(.white).stroke(color, lineWidth: 2.5).frame(width: 11.5, height: 11.5)
                    .position(x: end.x * width / 402, y: end.y + 3)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Invite

struct InvitePage: View {
    let stage: EntryStage
    let entry: Entry
    let people: any PeopleSource
    let group: SharingGroup.ID
    let name: String
    @State private var invite: GroupInvite?
    @State private var isMaking = false
    @State private var isCopied = false
    @Environment(\.dynamicTypeSize) private var type

    private var now: Date { people.now ?? .now }
    private var zone: TimeZone { people.now == nil ? .current : SampleFamily.zone }

    var body: some View {
        EntryPage(stage: stage, gap: 16) {
            VStack(alignment: .leading, spacing: 0) {
                EntryTitle(text: "Invite to \(name)")
                EntryWords("They install Keepsake, tap Join with a code and type this.").padding(.top, 6)
                if let problem = entry.problem { EntryError(text: problem).padding(.horizontal, 16).padding(.top, 8).transition(.opacity) }
                scene.padding(.top, 16)
            }
        } buttons: {
            if let invite {
                ShareLink(item: "Join \(name) on Keepsake. Tap Join with a code and type \(invite.spaced).") { EntryLabel(title: "Share code") }
                    .buttonStyle(PressStyle())
                EntryButton(title: isCopied ? "Copied" : "Copy", look: .second) { copy(invite) }
            } else {
                EntryButton(title: entry.problem == nil ? "Share code" : "Try again", look: entry.problem == nil ? .off : .main) { load(renew: false) }
                EntryButton(title: "Copy", look: .off) {}
            }
        }
        .animation(.easeOut(duration: 0.2), value: entry.problem)
        .animation(.easeOut(duration: 0.2), value: isMaking)
        .task { if invite == nil { load(renew: false) } }
        // A code that ends while it is being shown makes room for the next one.
        .task(id: invite?.expiresAt) {
            guard let invite else { return }
            try? await Task.sleep(for: .seconds(max(0, invite.expiresAt.timeIntervalSince(now))))
            if !Task.isCancelled { load(renew: true) }
        }
    }

    private var scene: some View {
        let isLarge = type > .xxLarge
        return ZStack(alignment: .topLeading) {
            Ground(line: 76)
            if let invite {
                WideWord(invite.spaced).fill(Color.ink).frame(width: stage.width - 32, height: 20).offset(x: 16, y: 74.75 - 20)
                    .opacity(isMaking ? 0.3 : 1)
                    .id(invite.code)
                    .transition(.opacity)
                    .accessibilityElement()
                    .accessibilityLabel("Code: \(InviteCode.spelled(invite.code))")
            } else if entry.problem == nil {
                ProgressView().tint(.second).frame(width: stage.width, height: 76)
            }
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Text(invite?.until(now: now, zone: zone) ?? " ").inter(15, 400, line: 20, wraps: true).frame(maxWidth: .infinity, alignment: .leading)
                Button(action: ask) { Text("Make a new one").inter(15, 600, line: 20).frame(minHeight: 44) }
                    .buttonStyle(PressStyle())
                    .padding(.vertical, -12)
                    .disabled(invite == nil || isMaking)
                    .opacity(invite == nil ? 0 : 1)
            }
            .padding(EdgeInsets(top: 88, leading: 16, bottom: 12, trailing: 16))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func ask() {
        guard let invite else { return }
        entry.question = Question(title: "Make a new code?", text: "\(invite.spaced) stops working.", no: "Cancel", yes: "Make a new code") { load(renew: true) }
    }

    private func load(renew: Bool) {
        guard !isMaking else { return }
        isMaking = true
        entry.problem = nil
        Task {
            do {
                var found = try await people.invite(to: group, renew: renew)
                // One from before may be too old by now.
                if found.isOver(now: now) { found = try await people.invite(to: group, renew: true) }
                withAnimation(.easeOut(duration: 0.2)) { invite = found }
            } catch {
                entry.problem = invite?.isOver(now: now) == false ? "Couldn’t make a new code. The old one still works." : GroupProblem(any: error).message
                refuse()
            }
            isMaking = false
        }
    }

    private func copy(_ invite: GroupInvite) {
        UIPasteboard.general.string = invite.spaced
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            isCopied = false
        }
    }
}

// MARK: Join

struct JoinPage: View {
    let stage: EntryStage
    let entry: Entry
    let world: EntryWorld
    /// Whether the letters came all at once.
    @State private var isPasted = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var problem: String? {
        if case .alreadyIn = entry.answer { return nil }
        return entry.answer?.sentence() ?? entry.problem
    }
    /// A code or a group that says no. Everything else can simply be sent again.
    private var isRefused: Bool { if case .notAsked = entry.answer { false } else { entry.answer?.group == nil && entry.answer != nil } }
    /// The one you are in already.
    private var known: SharingGroup? { if case .alreadyIn(let id) = entry.answer { world.group(id) } else { nil } }

    var body: some View {
        let isLarge = type > .xxLarge
        EntryPage(stage: stage, gap: 16) {
            VStack(alignment: .leading, spacing: 0) {
                let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
                layout {
                    EntryTitle(text: known.flatMap { entry.answer?.sentence($0.name) } ?? "Join with a code", takesFocus: known != nil)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if known == nil { PasteKey { paste($0) }.padding(.horizontal, 16).padding(.top, isLarge ? 4 : 19).padding(.bottom, -5) }
                }
                Group {
                    if let problem { EntryError(text: problem).padding(.horizontal, 16) }
                    else { EntryWords(known == nil ? "Someone in the group can send it to you." : "Everything in it is where you left it.") }
                }
                .padding(.top, 6)
                .transition(.opacity)
                scene.padding(.top, 16)
            }
        } buttons: {
            if let known {
                EntryButton(title: entry.answer?.button(known.name) ?? "Open group") { world.finish(known.id, false) }
            } else {
                EntryButton(title: "Join", look: canSend ? .main : .off, isWorking: entry.isWorking, action: send)
            }
        }
        .animation(.easeOut(duration: 0.2).delay(isRefused ? 0.12 : 0), value: problem)
    }

    private var canSend: Bool { entry.code.isComplete && !isRefused }

    // MARK: The code

    private var scene: some View {
        let piece = (stage.width - 98) / 8
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                Color.sky.frame(height: 68)
                PersonColor.all[PersonColor.yours].avatar.frame(height: 32)
            }
            CodeKeys(canSend: canSend, type: type, delete: delete, send: send).frame(width: 1, height: 1).accessibilityHidden(true)
            ForEach(0..<InviteCode.length, id: \.self) { index in
                place(index, piece: piece).offset(x: 13 + CGFloat(index) * (piece + 6) + (index > 3 ? 24 : 0))
            }
        }
        .frame(width: stage.width, height: 100, alignment: .topLeading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Code")
        .accessibilityValue(entry.code.spoken)
        .accessibilityAddTraits(.isButton)
    }

    private func place(_ index: Int, piece: CGFloat) -> some View {
        let letter = entry.code.places[index], isNext = entry.caret == index && !isRefused
        let color: Color = isRefused ? .destructive : isNext ? .teal : letter == nil ? .land : .edge
        return ZStack(alignment: .top) {
            Color.clear
            if let letter {
                Text(String(letter)).font(Font(Inter.font(44 * piece / 38, 700))).foregroundStyle(Color.ink).fixedSize()
                    // Its feet on the piece.
                    .alignmentGuide(.top) { $0[.firstTextBaseline] - 66 }
                    .id(letter)
                    .transition(.asymmetric(insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)), removal: .identity))
            } else if isNext {
                Capsule().fill(Color.teal).frame(width: 2, height: 28).offset(y: 32)
            }
            Capsule().fill(color).frame(width: piece, height: 4).offset(y: 66)
        }
        .frame(width: piece + 6, height: 100)
        .contentShape(.rect)
        .onTapGesture { if !entry.isWorking { entry.caret = min(index, entry.code.letters.count) } }
        .animation(.easeOut(duration: 0.16).delay(isPasted ? Double(index) * 0.02 : 0), value: letter)
        .animation(.easeOut(duration: 0.12), value: color)
    }

    /// Whatever was said about the code is no longer about this one.
    private func change(pasted: Bool = false) {
        isPasted = pasted
        entry.answer = nil
        entry.problem = nil
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func type(_ text: String) {
        guard !entry.isWorking else { return }
        if text.count > 2, let code = InviteCode(pasted: text) { return put(code) }
        var code = entry.code, caret = entry.caret
        for letter in text where code.put(letter, at: caret) { caret += 1 }
        guard caret != entry.caret else { return }
        change()
        (entry.code, entry.caret) = (code, caret)
    }

    private func delete() {
        guard !entry.isWorking, entry.caret > 0 else { return }
        change()
        entry.code.remove(before: entry.caret)
        entry.caret -= 1
    }

    private func put(_ code: InviteCode) {
        change(pasted: true)
        (entry.code, entry.caret) = (code, code.letters.count)
    }

    private func paste(_ text: String) {
        guard !entry.isWorking else { return }
        if let code = InviteCode(pasted: text) { return put(code) }
        entry.answer = nil
        entry.problem = InviteCode.nothingPasted
        refuse()
    }

    private func send() {
        guard let code = entry.code.code, canSend, !entry.isWorking else { return }
        entry.isWorking = true
        Task {
            let answer = await world.people.answer(to: code)
            entry.isWorking = false
            if case .joined(let id) = answer {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                return world.enter(id, .joined, entry)
            }
            entry.answer = answer
            entry.caret = code.count
            if answer.group == nil { refuse() }
        }
    }
}

// MARK: The question

struct QuestionPage: View {
    let stage: EntryStage
    let entry: Entry
    let world: EntryWorld
    let group: SharingGroup.ID
    let reason: ShareQuestion.Reason
    /// As it was when it was asked. The answer changes what would be asked.
    @State private var question: ShareQuestion?
    @State private var isAnswered = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(stage: EntryStage, entry: Entry, world: EntryWorld, group: SharingGroup.ID, reason: ShareQuestion.Reason) {
        (self.stage, self.entry, self.world, self.group, self.reason) = (stage, entry, world, group, reason)
        _question = State(initialValue: world.question(group, reason))
    }

    /// Only the Settings app can change a no.
    private var isOff: Bool { world.sharing.access == .off && !world.sharing.canStillAsk }

    var body: some View {
        EntryPage(stage: stage, gap: 24) {
            if let question {
                VStack(alignment: .leading, spacing: 0) {
                    EntryTitle(text: question.title).lineLimit(type > .xxLarge ? nil : 3)
                    Text(question.now).inter(17, 600, line: 24, wraps: true).padding(.horizontal, 16).padding(.top, 6)
                    EntryWords(isOff ? "Location is off for Keepsake. Turn it on in Settings." : question.offer)
                }
            }
        } buttons: {
            EntryButton(title: isOff ? "Open Settings" : "Share my location", action: share)
            EntryButton(title: "Not now", look: .second) {
                guard !isAnswered else { return }
                isAnswered = true
                world.answered(group)
                world.finish(group, false)
            }
        }
        // Another iPhone of yours can have answered in the meantime.
        .onAppear { if question == nil { world.finish(group, false) } }
    }

    private func share() {
        guard !isAnswered else { return }
        if isOff {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        } else if world.sharing.canStillAsk {
            entry.goOn(to: .asks(group, reason))
        } else {
            isAnswered = true
            world.share(group, entry, calm: reduceMotion)
        }
    }
}

extension EntryWorld {
    /// The ring around your face closes, and the app opens on the group that sees you now.
    func share(_ id: SharingGroup.ID, _ entry: Entry, calm: Bool) {
        answered(id)
        people.setSharing(true, with: id)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(calm ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.3)) { entry.ring = 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            finish(id, true)
        }
    }
}

// MARK: Before iPhone asks

struct AsksPage: View {
    let stage: EntryStage
    let entry: Entry
    let world: EntryWorld
    let group: SharingGroup.ID
    @State private var isAsking = false
    @State private var isDone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Large words take the place of the pictures, so that the last line, on allowing nothing, needs no scrolling.
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        EntryPage(stage: stage, gap: 16) {
            VStack(alignment: .leading, spacing: 0) {
                EntryTitle(text: "iPhone will ask you twice")
                EntryWords("First tap Allow While Using App,\nthen Change to Always Allow.", bold: "Allow While Using App", "Change to Always Allow").padding(.top, 6)
                scene("While using the app", "They only see you while Keepsake is open.", line: 104, height: 140) { BrokenGround() }.padding(.top, 16)
                scene("Always", "They see you even when Keepsake is closed.", line: 136, height: 172) { WholeGround(width: stage.width) }.padding(.top, 12)
                Text("If you allow nothing, you still see everyone who shares with you.").inter(15, 400, .second, line: 20, wraps: true)
                    .padding(.horizontal, 16).padding(.top, 16)
            }
        } buttons: {
            EntryButton(title: "Continue", action: goOn)
        }
        .onChange(of: world.tracker.permission) { finish() }
    }

    private func scene<Picture: View>(_ title: String, _ words: String, line: CGFloat, height: CGFloat, @ViewBuilder picture: () -> Picture) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).inter(17, 600, line: 22, wraps: true)
            Text(words).inter(15, 400, line: 20, wraps: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        // The picture stays at the lower edge when the words need more room.
        .padding(.bottom, type > .xxLarge ? 12 : height - 54)
        .background(alignment: .bottom) { if type <= .xxLarge { picture().frame(height: height).frame(maxWidth: .infinity) } }
        .background(Color.sky)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(words)")
    }

    private func goOn() {
        // A second tap means that iPhone doesn't ask, for whatever reason.
        if isAsking || world.tracker.permission != .notDetermined { return finish(isForced: true) }
        isAsking = true
        Task { await world.tracker.start() }
    }

    /// Whatever the answer was, the app opens.
    private func finish(isForced: Bool = false) {
        guard !isDone, isForced || world.tracker.permission != .notDetermined else { return }
        isDone = true
        switch world.tracker.permission {
        case .always, .whileInUse: world.share(group, entry, calm: reduceMotion)
        default:
            world.answered(group)
            world.finish(group, false)
        }
    }
}

/// Ground with three pieces of a day on it, and nothing known in between.
private struct BrokenGround: View {
    var body: some View {
        ZStack {
            Sketch(outline: "M-6 104H78C98 104 108 90 128 90H206C228 90 242 104 264 104H408V140H-6Z").fill(Color(hex: 0xD3E7EB))
            ForEach([CGFloat(16), 152, 330], id: \.self) { left in
                let right: CGFloat = left == 16 ? 56 : left == 152 ? 196 : 360, top: CGFloat = left == 152 ? 90 : 104
                Sketch(outline: "M\(left) \(top)H\(right)V140H\(left)Z").fill(Color.land)
                Sketch(outline: "M\(left + 1.25) \(top)H\(right - 1.25)").pen(.edge)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The same ground, known from one end to the other.
private struct WholeGround: View {
    let width: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Sketch(outline: "M-6 136H78C98 136 108 122 128 122H206C228 122 242 136 264 136H408V172H-6Z").fill(Color.land)
            Sketch(outline: "M-6 136H74M134 122H200M270 136H408").pen(.edge)
            Sketch(outline: "M78 136C98 136 108 122 126 122").pen(.edge, 5, [0.1, 8])
            Sketch(outline: "M206 122C228 122 242 136 264 136").pen(.edge, 5.5)
            FigureView(figure: .walking, person: .edge, ink: .ink).offset(x: 318 * width / 402, y: 135 - 74)
        }
        .accessibilityHidden(true)
    }
}
