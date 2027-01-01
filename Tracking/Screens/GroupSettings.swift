import SwiftUI

/// One group: who is in it, what it gets from you, and the way out.
struct GroupSettingsPage: View {
    let sharing: YourSharing
    let group: SharingGroup
    @Environment(\.openRoute) private var open
    @Environment(\.showGroup) private var showGroup
    @Environment(\.ask) private var ask

    private var people: any PeopleSource { sharing.people }

    var body: some View {
        let others = people.people(in: group.id), facts = people.facts(group)
        SettingsPageView(scrolledTitle: group.name, titleAt: 90) {
            VStack(spacing: 0) {
                if !others.isEmpty { WideFaces(people: others, count: facts.people - 1).padding(.bottom, 12) }
                Text(group.name).inter(28, 700, line: 34, tracking: -0.62, wraps: true).lineLimit(3).accessibilityAddTraits(.isHeader)
                Text(started(others, facts.people)).inter(15, 400, .second, line: 20, tracking: -0.17, wraps: true).padding(.top, 1)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            .accessibilityElement(children: .combine)
            SettingsSection(title: "People") {
                SettingsRow("set.members", "Members", value: SettingsValue("\(facts.people)"), hasLine: group.isOwner) { open(.settings(.members(group.id))) }
                if group.isOwner { SettingsRow("set.invite", "Invite someone", hasLine: false) { open(.entry(.invite(group.id, isNew: false))) } }
            }
            SettingsSection(title: "Your sharing") {
                SettingsRow("set.sharing", "Location sharing", value: sharing.value(group.id)) { open(.settings(.sharing(group.id))) }
                SettingsRow("set.history", "Activity and history", value: SettingsValue(SharedDays.title(group.historyDays)), hasLine: false) {
                    open(.settings(.history(group.id)))
                }
            }
            if group.isOwner {
                SettingsNote(text: "You started this group. Leaving or deleting it isn’t possible yet. You can \(group.isTrip ? "end the trip" : "pause your sharing") instead.")
                    .padding(.top, 26)
            }
            if let way = group.leaving(people, then: { showGroup(nil) }) {
                SettingsButton(title: way.yes, look: .red) { ask(way) }.padding(.horizontal, 16).padding(.top, 28)
            }
        }
    }

    private func started(_ others: [Person], _ count: Int) -> String {
        let all = Reach.people(count)
        if group.isOwner { return "\(all), started by you" }
        return others.first(where: \.isOwner).map { "\(all), started by \($0.name)" } ?? all
    }
}

extension SharingGroup {
    /// How you stop being part of it. Whoever started a group can't leave it, but can end a trip.
    @MainActor func leaving(_ people: any PeopleSource, then done: @escaping @MainActor () -> Void) -> Question? {
        if !isOwner {
            let owner = people.people(in: id).first(where: \.isOwner)?.name ?? "whoever started it"
            return Question(title: "Leave \(name)?",
                            text: "You stop seeing each other right away, and they can no longer open your days. Coming back takes a new code from \(owner).",
                            no: "Stay", yes: "Leave group") {
                try await people.leave(id)
                done()
            }
        }
        guard isTrip else { return nil }
        return Question(title: "End \(name)?", text: "Everyone stops seeing each other in this trip right away. This can’t be undone.", no: "Keep", yes: "End trip") {
            try await people.endTrip(id)
            done()
        }
    }

    @MainActor func removing(_ person: Person, _ people: any PeopleSource) -> Question {
        Question(title: "Remove \(person.name)?", text: "You stop seeing each other right away, and the group can no longer open \(person.name)’s days.",
                 no: "Keep", yes: "Remove") {
            try await people.remove(person.id, from: id)
        }
    }
}

/// Everyone in a group, you first.
struct MembersPage: View {
    let sharing: YourSharing
    let group: SharingGroup
    @State private var isTrying = false
    @Environment(\.openRoute) private var open
    @Environment(\.ask) private var ask

    private var people: any PeopleSource { sharing.people }

    var body: some View {
        let others = people.people(in: group.id)
        // Nobody else, or nobody read yet. The two must not look the same.
        let isMissing = others.isEmpty && group.memberCount > 1
        SettingsPageView(title: "Members", subtitle: group.name) {
            VStack(spacing: 0) {
                SettingsRow(title: "You", detail: group.isOwner ? "Started this group" : nil, inset: 76, height: 72, hasLine: !others.isEmpty || isMissing || group.isOwner,
                            action: { open(.settings(.account)) }) { Face(likeness: people.yourLikeness, size: 48) }
                ForEach(others) { row($0, hasLine: group.isOwner || $0.id != others.last?.id) }
                if isMissing { missing }
                if group.isOwner {
                    SettingsRow(title: "Invite someone", inset: 76, height: 72, hasLine: false, hasChevron: false, action: { open(.entry(.invite(group.id, isNew: false))) }) {
                        Icon("plus.small", 20).frame(width: 48, height: 48).background(Color.soft, in: .circle)
                    }
                }
            }
            .padding(.top, 4)
            if others.isEmpty, !isMissing {
                SettingsNote(text: group.isOwner ? "Nobody else is here yet. Send someone a code and they can join." : "Nobody else is here yet. Whoever started the group can invite people.")
                    .padding(.top, 12)
            }
        }
    }

    private func row(_ person: Person, hasLine: Bool) -> some View {
        let isPaused = person.sharing == .paused
        return SettingsRow(title: person.name, detail: person.isOwner ? "Started this group" : nil, value: isPaused ? SettingsValue("Paused") : nil, inset: 76, height: 72,
                           hasLine: hasLine, hasChevron: false, action: nil) {
            Face(likeness: person.likeness, size: 48, ring: isPaused ? .inside : .none)
        }
        .padding(.trailing, group.isOwner ? 52 : 0)
        // The line goes on under the dots.
        .overlay(alignment: .bottomTrailing) { if group.isOwner, hasLine { Color.hairline.frame(width: 60, height: 1).padding(.trailing, 16) } }
        .overlay(alignment: .trailing) {
            if group.isOwner {
                Menu {
                    Button("Remove from group", role: .destructive) { ask(group.removing(person, people)) }
                } label: {
                    HStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.second).frame(width: 4.5, height: 4.5) } }
                        .frame(width: 44, height: 44).contentShape(.rect)
                }
                .padding(.trailing, 4)
                .accessibilityLabel("More for \(person.name)")
            }
        }
    }

    private var missing: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsNote(text: "The other members aren’t on this iPhone yet. Check your connection and try again.")
            SettingsButton(title: "Try again", isWorking: isTrying) {
                isTrying = true
                Task {
                    await people.refresh()
                    await people.lookAround()
                    isTrying = false
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 16)
    }
}

/// Who you are in Keepsake.
struct AccountPage: View {
    let people: any PeopleSource
    @Environment(\.openRoute) private var open
    @Environment(\.showGroup) private var showGroup
    @Environment(\.ask) private var ask
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        SettingsPageView(title: "Account") {
            if let you = people.account {
                Face(likeness: people.yourLikeness, size: 84).frame(maxWidth: .infinity).padding(.top, 8).padding(.bottom, 24)
                SettingsRow(plain: "Name", value: SettingsValue(you.name)) { open(.settings(.name)) }
                // A long one goes under its title, or it would not fit beside it.
                let isLong = type > .xxLarge || you.email.count > 28
                SettingsRow(plain: "Email", detail: isLong ? SettingsHome.breaking(you.email) : nil, value: isLong ? nil : SettingsValue(you.email), hasLine: false, hasChevron: false, action: nil)
                SettingsNote(text: "Everyone in your groups sees your name. Nobody sees your email.").padding(.top, 7)
                SettingsButton(title: "Sign out") {
                    ask(Question(title: "Sign out?", text: "Your groups stop getting new places from this iPhone. Your days stay on it.", no: "Stay", yes: "Sign out") {
                        try await people.signOut()
                        showGroup(nil)
                    })
                }
                .padding(.horizontal, 16)
                .padding(.top, 24)
                SettingsNote(text: "Your groups stop getting new places from this iPhone. Your days stay on it.").padding(.top, 12)
                SettingsNote(text: "Deleting your account isn’t possible in the app yet.").padding(.top, 24)
            } else {
                SettingsNote(text: "Nobody is signed in on this iPhone. Your days are kept here and nobody else can see them.").padding(.top, 12)
            }
        }
    }
}

/// Another name for you, in all your groups at once.
struct NameSettingsPage: View {
    let people: any PeopleSource
    @State private var name = ""
    @State private var problem: String?
    @State private var isWorking = false
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPageView(title: "Name") {
            VStack(alignment: .leading, spacing: 8) {
                EntryField(hint: "Your name", text: Binding { name } set: { text in
                    guard text != name else { return }
                    (name, problem) = (String(text.prefix(30)), nil)
                }, isWrong: problem != nil, isFocused: $isFocused)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { save() }
                if let problem { EntryError(text: problem) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            SettingsNote(text: "Everyone in your groups sees your name.").padding(.top, 12)
            SettingsButton(title: "Save", look: .main, isWorking: isWorking) { save() }.padding(.horizontal, 16).padding(.top, 24)
        }
        .onAppear { name = people.account?.name ?? "" }
    }

    private func save() {
        guard !isWorking else { return }
        guard let clean = Account.cleanName(name) else {
            problem = "Type a name first."
            return
        }
        isWorking = true
        Task {
            do {
                try await people.rename(clean)
                dismiss()
            } catch { problem = GroupProblem(any: error).message }
            isWorking = false
        }
    }
}

/// What iPhone lets Keepsake know, and what that does to your days.
struct AccessPage: View {
    let sharing: YourSharing
    @State private var showsRecording = false
    @Environment(\.openURL) private var openURL
    @Environment(\.startRecording) private var startRecording

    private var access: Reach.Access { sharing.access }
    private var isFine: Bool { access == .always && sharing.isPrecise }

    var body: some View {
        SettingsPageView(title: "iPhone location access") {
            if access == .whileOpen { picture.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).inter(22, 700, line: 28, tracking: -0.4, wraps: true).accessibilityAddTraits(.isHeader)
                Text(line).inter(15, 400, .second, line: 20, tracking: -0.17, wraps: true)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            SettingsLine().padding(.top, 13)
            if access != .always || isFine {
                SettingsRow(plain: "Location", detail: access == .always ? nil : "Choose Always to avoid gaps",
                            value: access == .always ? SettingsValue("Always") : access == .whileOpen ? SettingsValue("While Using", .warning) : SettingsValue("Off", .warning),
                            height: isFine ? 60 : 80, hasLine: showsPrecise || !Demo.isOn, hasChevron: false, action: nil)
            }
            if showsPrecise {
                SettingsRow(plain: "Precise Location", detail: sharing.isPrecise ? nil : "Turn it on, so your place is exact",
                            value: sharing.isPrecise ? SettingsValue("On") : SettingsValue("Off", .warning), height: isFine ? 60 : 80, hasLine: !Demo.isOn, hasChevron: false, action: nil)
            }
            if !Demo.isOn {
                SettingsRow(plain: "Recording details", hasLine: false) { showsRecording = true }
            }
        } footer: {
            if !isFine {
                SettingsButton(title: sharing.canStillAsk ? "Allow location" : "Open iPhone Settings", look: .main) {
                    if sharing.canStillAsk { startRecording() } else if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 50)
                .background(.white)
            }
        }
        .sheet(isPresented: $showsRecording) { RecordingControls(tracker: sharing.tracker) }
    }

    /// Without any access there is nothing that could be exact.
    private var showsPrecise: Bool { isFine || (access != .off && !sharing.isPrecise) }

    private var title: String {
        switch access {
        case .off: "Keepsake can’t see where you are"
        case .whileOpen: "Your days can have gaps"
        case .always: isFine ? "Everything is on" : "Your place is only rough"
        }
    }

    private var line: String {
        switch access {
        case .off: "Nothing is recorded, and your groups don’t see where you are."
        case .whileOpen: "Keepsake only sees where you are while it’s open."
        case .always: isFine ? "Your days are recorded even while Keepsake is closed." : "Keepsake only gets an area a few kilometres wide."
        }
    }

    /// A drawn walk that has a hole in it. Never your own.
    private var picture: some View {
        ZStack(alignment: .topLeading) {
            Color(hex: 0xEDEEF1).overlay { Image("access.gap").resizable().scaledToFill() }
            Text("Keepsake was closed").inter(13, 600, .warning, line: 18, tracking: -0.14)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.white, in: .rect(cornerRadius: 12, style: .continuous))
                .shade(0x17172F, 0.12, y: 2, blur: 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.top, 92).padding(.trailing, 33)
        }
        .frame(height: 220)
        .frame(maxWidth: .infinity)
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A walk on a map, with a gap where Keepsake was closed")
    }
}
