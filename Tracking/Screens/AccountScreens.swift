import SwiftUI

struct AccountScreen: View {
    let people: any PeopleSource
    @State var question: Question?
    @Environment(\.openRoute) private var open
    @Environment(\.showGroup) private var showGroup
    @Environment(\.comesLater) private var comesLater

    private let quiet = Design.Palette.secondary
    private let red = Design.Palette.destructive

    var body: some View {
        TitledPage(title: "Account", fill: Design.Palette.canvas, header: .account) {
            if let you = people.account { signedIn(you) } else {
                Text("Nobody is signed in on this iPhone. Your days are kept here and nobody else can see them.")
                    .type(.body, quiet).multilineTextAlignment(.center).padding(.horizontal, 46).padding(.top, 200)
            }
        } footer: { EmptyView() }
        .asks($question)
    }

    private func signedIn(_ you: YourAccount) -> some View {
        VStack(spacing: 0) {
            Button { open(.page(.name)) } label: {
                HStack(spacing: 14) {
                    Avatar(look: 4, size: 82)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(you.name).type(.title)
                        Text(you.email).type(.caption, quiet)
                    }
                    .offset(y: 2.5)
                    Spacer(minLength: 0)
                    Icon("chevron.settings", 15, Design.Palette.secondary).offset(y: 1)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, Design.Space.sm)
                .frame(minHeight: 113)
                .card()
            }
            .buttonStyle(PressStyle())
            .padding(.top, 19)
            rows([("pencil", "Edit profile"), ("account.picture", "My memories"), ("account.route", "Trips"), ("row.clock", "Personal timeline"), ("account.pin", "Saved places")])
                .padding(.top, 18)
            rows([("device", "Account & device"), ("account.help", "Help & support")]).padding(.top, 19)
            Button {
                question = Question(icon: "leave.group", title: "Sign out?", text: "Your groups stop getting new places from this iPhone. Your days stay on it.",
                                    yes: "Sign out") {
                    try await people.signOut()
                    showGroup(nil)
                }
            } label: {
                HStack(spacing: 16) {
                    Icon("leave", 22, red)
                    Text("Sign out").type(.body, red)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, Design.Space.xs)
                .frame(minHeight: 57)
                .card()
            }
            .buttonStyle(PressStyle())
            .padding(.top, 23)
        }
        .padding(.horizontal, 18)
    }

    private func rows(_ rows: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.1) { icon, name in
                Button { if name == "Edit profile" { open(.page(.name)) } else { comesLater(name) } } label: {
                    HStack(spacing: 16) {
                        Icon(icon, 22)
                        Text(name).type(.body)
                        Spacer(minLength: 0)
                        Icon("chevron.settings", 14, Design.Palette.secondary).offset(y: 1.5)
                    }
                    .padding(.leading, 17)
                    .padding(.trailing, 11)
                    .padding(.vertical, Design.Space.xs)
                    .frame(minHeight: 59)
                    .overlay(alignment: .bottom) { if name != rows.last?.1 { Design.Palette.divider.frame(height: 1).padding(.leading, 55) } }
                }
                .buttonStyle(PressStyle())
            }
        }
        .card()
    }
}

/// The name your groups see. Asked once, right after the first sign-in.
struct NameScreen: View {
    @State var name: String
    let isNew: Bool
    let save: @MainActor (String) async throws -> Void
    @State private var isWorking = false
    @State private var problem: String?
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PlainPage(icon: "pencil", title: isNew ? "What should people call you?" : "Your name",
                  text: "Everyone in your groups sees this name on the map.", back: isNew ? nil : { dismiss() }) {
            BigField(prompt: "Your name", text: $name, focus: $isTyping)
                .textContentType(.givenName)
                .submitLabel(.done)
                .onSubmit(submit)
            ProblemText(text: problem)
            WideButton(title: isNew ? "Continue" : "Save", isWorking: isWorking, isEnabled: Account.cleanName(name) != nil, action: submit)
        }
    }

    private func submit() {
        guard let clean = Account.cleanName(name), !isWorking else { return }
        isTyping = false
        isWorking = true
        problem = nil
        Task {
            do {
                try await save(clean)
                if !isNew { dismiss() }
            } catch { problem = GroupProblem(any: error).message }
            isWorking = false
        }
    }
}

/// Email first, then the link or the code that arrives there. No password.
struct SignInScreen: View {
    let form: AuthScreenState
    let sendCode: @MainActor (String) async -> Void
    let check: @MainActor (String) async -> Void
    let useAnotherEmail: @MainActor () -> Void
    @State var email = ""
    @State var code = ""

    var body: some View {
        switch form.step {
        case .email:
            PlainPage(icon: "mail", title: "Sign in to Keepsake", text: "We’ll email you a link. No password, and no account to set up first.") {
                BigField(prompt: "Email", text: $email, isWrong: form.errorMessage != nil)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.continue)
                    .onSubmit(send)
                ProblemText(text: form.errorMessage)
                WideButton(title: "Email me a link", isWorking: form.isWorking, isEnabled: !email.isEmpty, action: send)
            }
            .onAppear { if email.isEmpty { email = form.email } }
        case .code:
            PlainPage(icon: "mail", title: "Check your email", text: "Tap the link we sent to \(form.email) on this iPhone. Reading it on a computer? Copy the link without opening it, and paste it here.", back: {
                code = ""
                useAnotherEmail()
            }) {
                BigField(prompt: "Link or code", text: $code, isWrong: form.errorMessage != nil, pastes: true)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(submit)
                    // A whole link can only have been pasted, and needs no further tap.
                    .onChange(of: code) { before, now in if now.contains("://"), !before.contains("://"), now.count > before.count + 10 { submit() } }
                ProblemText(text: form.errorMessage)
                WideButton(title: "Sign in", isWorking: form.isWorking, isEnabled: code.count >= 6, action: submit)
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let wait = form.resendAvailableAt.map { Int($0.timeIntervalSince(time.date).rounded(.up)) } ?? 0
                    Button {
                        code = ""
                        Task { await sendCode(form.email) }
                    } label: {
                        Text(wait > 0 ? "Send a new email in \(wait) s" : "Send a new email").type(.button, wait > 0 ? Design.Palette.secondary : .teal)
                            .frame(minHeight: Design.Size.tap)
                    }
                    .buttonStyle(PressStyle())
                    .disabled(wait > 0 || form.isWorking)
                }
            }
        }
    }

    private func send() { Task { await sendCode(email) } }
    private func submit() { Task { await check(code) } }
}

/// The pages no board shows yet, laid out like the one for joining with a code.
struct PlainPage<Content: View>: View {
    let icon: String
    let title: String
    let text: String
    var back: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            ScrollView {
                VStack(spacing: 12) {
                    Icon(icon, 37, .teal).frame(width: 92, height: 92).background(Color.mint, in: .circle)
                    Text(title).type(.title).padding(.top, 12).accessibilityAddTraits(.isHeader)
                    Text(text).type(.body, Design.Palette.secondary).padding(.top, -5).padding(.bottom, 16)
                    content
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 118)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .overlay(alignment: .topLeading) {
                if let back { RoundButton(icon: "back.day", label: "Back", iconSize: 20, fill: .surface, action: back).offset(x: 20, y: 23) }
            }
            .padding(.top, stage.top)
            .ignoresSafeArea()
        }
        .page(Design.Palette.canvas)
    }
}
