import SwiftUI
import UIKit

enum GroupPage: Hashable {
    /// Someone without any group yet.
    case start
    case create, join, invite, manage, members, history, account, name
}

struct GroupPageView: View {
    let page: GroupPage
    let people: any PeopleSource
    let group: SharingGroup

    /// The group as it is now. A page can outlive it by a moment, right after you leave.
    private var current: SharingGroup { people.groups.first { $0.id == group.id } ?? group }

    var body: some View {
        switch page {
        case .start: StartScreen()
        case .create: CreateGroupScreen(people: people)
        case .join: JoinGroupScreen(people: people)
        case .invite: InviteScreen(people: people, group: current)
        case .manage: ManageGroupScreen(people: people, group: current)
        case .members: MembersScreen(people: people, group: current)
        case .history: SharedHistoryScreen(people: people, group: current)
        case .account: AccountScreen(people: people)
        case .name: NameScreen(name: people.account?.name ?? "", isNew: false) { try await people.rename($0) }
        }
    }
}

// MARK: Starting one

private struct StartScreen: View {
    @Environment(\.openRoute) private var open

    var body: some View {
        TitledPage {
            VStack(spacing: 15) {
                Icon("people", 27, .teal).frame(width: 64, height: 64).background(Color.mint, in: .circle)
                Text("No group yet").inter(23, 730, line: 30)
                Text("Create one for the people you want to see, or join with their code.")
                    .inter(15, 460, Color(hex: 0x656C80), line: 20, wraps: true).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 46)
            .padding(.top, 190)
        } footer: {
            VStack(spacing: 10) {
                WideButton(title: "Create group") { open(.page(.create)) }
                WideButton(title: "Join group", look: .plain) { open(.page(.join)) }
            }
            .padding(.horizontal, 24)
        }
    }
}

struct CreateGroupScreen: View {
    let people: any PeopleSource
    @State var name = ""
    @State private var isTrip = false
    @State private var isWorking = false
    @State private var problem: String?
    @State private var made: SharingGroup?
    @FocusState private var isTyping: Bool
    @Environment(\.comesLater) private var comesLater

    private let gray = Color(hex: 0x586779)

    var body: some View {
        if let made { InviteScreen(people: people, group: made, isNew: true) } else { form }
    }

    private var form: some View {
        TitledPage(title: "Create group") {
            VStack(alignment: .leading, spacing: 0) {
                cover.frame(maxWidth: .infinity).padding(.top, 14)
                field("Group name") {
                    TextField("", text: $name, prompt: Text("Name your group").foregroundStyle(Color(hex: 0x657487)))
                        .inter(15, 560, line: 21).focused($isTyping).submitLabel(.done).accessibilityLabel("Group name")
                }
                .contentShape(.rect)
                .onTapGesture { isTyping = true }
                .padding(.top, 20)
                Button { comesLater("Group descriptions") } label: {
                    field("Description (optional)") { Text("Add a description…").inter(15, 430, Color(hex: 0x657487), line: 21) }
                }
                .buttonStyle(PressStyle())
                .padding(.top, 8)
                Text("Group icon").inter(13, 600, gray, line: 18).padding(.top, 16)
                HStack(spacing: 20) {
                    ForEach(0..<Cover.count, id: \.self) { look in
                        Button { if look > 0 { comesLater("Choosing a group icon") } } label: {
                            Cover(look: look, size: look == 0 ? 54 : 58).clipShape(.circle).frame(width: 62, height: 62)
                                .overlay { if look == 0 { Circle().strokeBorder(Color.teal, lineWidth: 2) } }
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Group icon \(look + 1)")
                        .accessibilityAddTraits(look == 0 ? .isSelected : [])
                    }
                }
                .padding(.top, 10)
                Text("Privacy").inter(13, 600, gray, line: 18).padding(.top, 23)
                choice("lock", "Invite only", "Only invited people can join", isOn: true) {}.padding(.top, 5)
                choice("link", "Anyone with link", "Anyone with the link can join", isOn: false) { comesLater("Joining with a link") }.padding(.top, 3)
                Text("Kind of group").inter(13, 600, gray, line: 18).padding(.top, 28)
                HStack(spacing: 10) {
                    kind("Stays", "Family or friends", trip: false)
                    kind("Trip", "Until you end it", trip: true)
                }
                .padding(.top, 9)
            }
            .padding(.horizontal, 24)
        } footer: {
            VStack(spacing: 8) {
                ProblemText(text: problem)
                WideButton(title: "Create group", isWorking: isWorking, isEnabled: Account.cleanName(name) != nil, action: create)
            }
            .padding(.horizontal, 24)
        }
    }

    private var cover: some View {
        Cover(look: 0, size: 116).clipShape(.circle)
            .overlay(alignment: .topLeading) {
                RoundButton(icon: "photo.camera", label: "Choose a picture", iconSize: 18, size: 38, fill: .white) { comesLater("Group pictures") }
                    .offset(x: 82, y: 82)
            }
    }

    private func field(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).inter(13, 500, gray, line: 18)
            value()
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 64)
        .background(Color(hex: 0xEFF2F5), in: .rect(cornerRadius: 15, style: .circular))
    }

    private func choice(_ icon: String, _ title: String, _ detail: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Icon(icon, 19).frame(width: 38, height: 38).background(Color(hex: 0xEFF2F5), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).inter(15, 560, line: 21)
                    Text(detail).inter(13, 440, gray, line: 18)
                }
                Spacer(minLength: 0)
                if isOn { Icon("check", 17, .white).frame(width: 28, height: 28).background(Color.teal, in: .circle) }
                else { Circle().strokeBorder(Color(hex: 0x82929D), lineWidth: 1.6).frame(width: 28, height: 28) }
            }
            .frame(height: 62)
            .overlay(alignment: .bottom) { Color(hex: 0xE5E9EE).frame(height: 1) }
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func kind(_ title: String, _ detail: String, trip: Bool) -> some View {
        let isOn = isTrip == trip
        return Button { isTrip = trip } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).inter(15, 560, line: 21)
                Text(detail).inter(13, 440, gray, line: 18)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 60)
            .card(15, fill: Color(hex: 0xEFF2F5), border: isOn ? .teal : .clear, width: 2)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func create() {
        guard let clean = Account.cleanName(name) else { return }
        isTyping = false
        isWorking = true
        problem = nil
        Task {
            do {
                let id = try await people.create(clean, isTrip: isTrip)
                made = people.groups.first { $0.id == id } ?? SharingGroup(id: id, name: clean, memberCount: 1, isTrip: isTrip, isOwner: true)
            } catch { problem = GroupProblem(any: error).message }
            isWorking = false
        }
    }
}

/// The code that lets people in, big enough to read out.
struct InviteScreen: View {
    let people: any PeopleSource
    let group: SharingGroup
    var isNew = false
    @State private var invite: GroupInvite?
    @State private var problem: String?
    @State private var isWorking = false
    @State private var copied = false
    @Environment(\.showGroup) private var showGroup

    var body: some View {
        TitledPage(title: isNew ? group.name : "Invite members", back: isNew ? { showGroup(group.id) } : nil) {
            VStack(spacing: 0) {
                Icon("invite", 37, .teal).frame(width: 92, height: 92).background(Color.mint, in: .circle).padding(.top, 67)
                Text(isNew ? "Invite your people" : "Invite with a code").inter(20, 650, line: 26).padding(.top, 24)
                Text("They install Keepsake, tap Join group and enter this code.")
                    .inter(15, 440, Color(hex: 0x586779), line: 19, wraps: true).multilineTextAlignment(.center).padding(.top, 7)
                Button(action: copy) {
                    Text(invite?.spaced ?? " ").inter(26, 700, line: 34, tracking: 2)
                        .frame(maxWidth: .infinity).frame(height: 76)
                        .card(15, fill: Color(hex: 0xEFF2F5), border: Color(hex: 0xCDD8DA), width: 1.5)
                        .overlay { if invite == nil, problem == nil { ProgressView() } }
                }
                .buttonStyle(PressStyle())
                .disabled(invite == nil)
                .accessibilityIdentifier("invite-code")
                .accessibilityHint("Copies the code")
                .padding(.top, 38)
                if let problem { ProblemText(text: problem).padding(.top, 9) } else if let invite {
                    Text(copied ? "Copied" : "Works until \(Words.day(invite.expiresAt, .current)), \(Words.time(invite.expiresAt, .current))")
                        .inter(13, 500, Color(hex: 0x586779), line: 18).padding(.top, 9)
                }
                if let invite {
                    ShareLink(item: "Join “\(group.name)” on Keepsake with this code: \(invite.spaced)") { WideLabel(title: "Share code") }
                        .buttonStyle(PressStyle()).padding(.top, 22)
                    Button { load(renew: true) } label: { Text("Make a new code").inter(15, 650, .teal, line: 21).frame(height: 44) }
                        .buttonStyle(PressStyle()).disabled(isWorking).padding(.top, 8)
                } else if problem != nil {
                    WideButton(title: "Try again", isWorking: isWorking) { load(renew: false) }.padding(.top, 22)
                }
            }
            .padding(.horizontal, 24)
        } footer: {
            if isNew { WideButton(title: "Go to group", look: .plain) { showGroup(group.id) }.padding(.horizontal, 24) }
        }
        .task { if invite == nil { load(renew: false) } }
    }

    private func copy() {
        guard let invite else { return }
        UIPasteboard.general.string = invite.spaced
        copied = true
    }

    private func load(renew: Bool) {
        guard !isWorking else { return }
        isWorking = true
        problem = nil
        copied = false
        Task {
            do { invite = try await people.invite(to: group.id, renew: renew) } catch { problem = GroupProblem(any: error).message }
            isWorking = false
        }
    }
}

// MARK: Joining one

struct JoinGroupScreen: View {
    let people: any PeopleSource
    @State var code = ""
    @State var problem: GroupProblem?
    @State private var isWorking = false
    @State private var joined: SharingGroup?
    @FocusState private var isTyping: Bool
    @Environment(\.comesLater) private var comesLater
    @Environment(\.showGroup) private var showGroup

    private let gray = Color(hex: 0x586779)
    private var isComplete: Bool { code.filter { $0.isLetter || $0.isNumber }.count == 8 }

    var body: some View {
        if let joined { JoinedScreen(group: joined) } else { form }
    }

    private var form: some View {
        TitledPage(title: "Join group", end: 54) {
            VStack(spacing: 0) {
                Icon("join.people", 37, .teal).frame(width: 92, height: 92).background(Color.mint, in: .circle).padding(.top, 67)
                Text("Join with a code").inter(20, 650, line: 26).padding(.top, 24)
                Text("Enter the invite code from your friend.").inter(15, 440, gray, line: 19).padding(.top, 7)
                BigField(prompt: "Invite code", text: $code, isWrong: problem == .expiredCode)
                    .focused($isTyping)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.join)
                    .onSubmit(join)
                    .onChange(of: code) { if problem != nil, !isWorking { problem = nil } }
                    .padding(.top, 38)
                if let problem { ProblemText(text: problem.message).padding(.top, 7).padding(.leading, 1) }
                WideButton(title: "Join group", isWorking: isWorking, isEnabled: isComplete && problem != .expiredCode, action: join)
                    .padding(.top, problem == nil ? 19 : 26)
                HStack(spacing: 14) {
                    Color(hex: 0xE5E9EE).frame(height: 1)
                    Text("or").inter(14, 480, gray, line: 19)
                    Color(hex: 0xE5E9EE).frame(height: 1)
                }
                .padding(.horizontal, 19)
                .frame(height: 32)
                .padding(.top, problem == nil ? 18 : 16)
                .padding(.bottom, problem == nil ? 17 : 14)
                WideButton(title: "Scan QR code", icon: "qr", look: .plain) { comesLater("Scanning a code") }
            }
            .padding(.horizontal, 24)
        } footer: {
            VStack(spacing: 0) {
                Text("Need an invite?").inter(14, 450, gray, line: 19)
                ShareLink(item: "Can you send me the code for your Keepsake group?") {
                    Text("Ask a friend").inter(15, 650, .teal, line: 21).frame(height: 29)
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private func join() {
        guard isComplete, !isWorking else { return }
        isTyping = false
        isWorking = true
        problem = nil
        Task {
            do {
                let id = try await people.join(code)
                // Back in a group where you are already sharing: nothing to explain.
                if people.isSharing(with: id) { showGroup(id) }
                else { joined = people.groups.first { $0.id == id } ?? SharingGroup(id: id, name: "Your group", memberCount: 2) }
            } catch { problem = GroupProblem(any: error) }
            isWorking = false
        }
    }
}

/// Joining never shares anything by itself, and this says so.
struct JoinedScreen: View {
    let group: SharingGroup
    @Environment(\.showGroup) private var showGroup
    @Environment(\.openRoute) private var open

    var body: some View {
        TitledPage(fill: Color(hex: 0xF6F7F8), end: 47, back: { showGroup(group.id) }) {
            VStack(spacing: 12) {
                Cover(look: group.cover, size: 88).clipShape(.circle)
                Text("Joined").inter(12, 700, .teal, line: 16).padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color.mint, in: .rect(cornerRadius: 13, style: .circular))
                Text(group.name).inter(26, 740, Color(hex: 0x182236), line: 34)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your location is not shared").inter(16, 700, Color(hex: 0x19263A), line: 21)
                    Text("You can use the group without sharing where you are. Change this anytime in Location Sharing.")
                        .inter(14, 450, Color(hex: 0x4D5D70), line: 21, wraps: true)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(18, border: Color(hex: 0xE1E7EA))
                .padding(.top, 7)
            }
            .padding(.horizontal, 24)
            .padding(.top, 29)
        } footer: {
            VStack(spacing: 10) {
                WideButton(title: "Go to group", height: 52) { showGroup(group.id) }
                WideButton(title: "Review sharing options", look: .soft, height: 48) {
                    showGroup(group.id)
                    open(.sharing)
                }
            }
            .padding(.horizontal, 24)
        }
    }
}

// MARK: Looking after one

extension SharingGroup {
    /// How you stop being part of it. Whoever started a group can't leave it, but can end a trip.
    @MainActor func leaving(_ people: any PeopleSource, then done: @escaping @MainActor () -> Void) -> Question {
        if !isOwner {
            return Question(icon: "leave.group", title: "Leave \(name)?", text: "You’ll stop sharing with this group and lose access to its shared content.",
                            yes: "Leave group") {
                try await people.leave(id)
                done()
            }
        }
        if isTrip {
            return Question(icon: "leave.group", title: "End \(name)?", text: "Everyone stops seeing each other in this trip. This can’t be undone.",
                            yes: "End trip") {
                try await people.endTrip(id)
                done()
            }
        }
        return Question(icon: "leave.group", title: "You started this group", text: "So you can’t leave it yet. You can stop sharing your location with it instead.",
                        yes: "Pause my sharing") { people.setSharing(false, with: id) }
    }

    var leavingTitle: String { isOwner && isTrip ? "End trip" : "Leave group" }
}

struct ManageGroupScreen: View {
    let people: any PeopleSource
    let group: SharingGroup
    @State var question: Question?
    @Environment(\.openRoute) private var open
    @Environment(\.showGroup) private var showGroup
    @Environment(\.comesLater) private var comesLater

    private let red = Color(hex: 0xBA2637)

    var body: some View {
        TitledPage(title: group.name, fill: Color(hex: 0xF7F8FA), header: .manage) {
            VStack(spacing: 13) {
                Cover(look: group.cover, size: 110).clipShape(.circle)
                    .overlay(alignment: .topLeading) {
                        RoundButton(icon: "manage.camera", label: "Choose a picture", iconSize: 20, size: 40, fill: .white) { comesLater("Group pictures") }
                            .offset(x: 72, y: 72)
                    }
                    .padding(.bottom, 1)
                card {
                    row("document", "Group name", subtitle: group.name) { comesLater("Renaming a group") }
                    divider
                    row("manage.picture", "Group icon") { comesLater("Choosing a group icon") } trailing: {
                        Cover(look: group.cover, size: 29).clipShape(.rect(cornerRadius: 7, style: .circular))
                    }
                    divider
                    row("people", "Group members", subtitle: group.members) { open(.page(.members)) } trailing: {
                        FaceStack(people: Array(people.likenesses(in: group.id).prefix(3)), size: 23, step: 21)
                    }
                    if group.isOwner {
                        divider
                        row("invite", "Invite members") { open(.page(.invite)) }
                    }
                }
                card {
                    row("manage.pin", "Location sharing", value: people.isSharing(with: group.id) ? "On" : "Paused") { open(.sharing) }
                    divider
                    row("manage.chat", "Group chat") { comesLater("Group chat") }
                    divider
                    row("manage.picture", "Shared media", value: "Photos, videos, notes") { comesLater("Shared media") }
                }
                card {
                    row("leave.group", group.leavingTitle, color: red) { question = group.leaving(people) { showGroup(nil) } }
                    if group.isOwner {
                        divider
                        row("trash", "Delete group", color: red) { comesLater("Deleting a group") }
                    }
                }
            }
            .padding(.horizontal, 18)
        } footer: { EmptyView() }
        .asks($question)
    }

    private var divider: some View { Color(hex: 0xE7EAF0).frame(height: 1) }

    private func card(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0, content: rows).padding(.top, 1).padding(.bottom, 2).card(18, border: Color(hex: 0xE7EAF0))
    }

    private func row(_ icon: String, _ title: String, subtitle: String? = nil, value: String? = nil, color: Color = .ink,
                     action: @escaping () -> Void) -> some View {
        row(icon, title, subtitle: subtitle, value: value, color: color, action: action) { EmptyView() }
    }

    private func row(_ icon: String, _ title: String, subtitle: String? = nil, value: String? = nil, color: Color = .ink,
                     action: @escaping () -> Void, @ViewBuilder trailing: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Icon(icon, 20, color).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).inter(15, 570, color, line: 20)
                    if let subtitle { Text(subtitle).inter(12, 450, Color(hex: 0x656C80), line: 16) }
                }
                Spacer(minLength: 0)
                if let value { Text(value).inter(13, 500, Color(hex: 0x656C80), line: 17) }
                trailing()
                if color == .ink { Icon("chevron.right", 15, Color(hex: 0x81879A)) }
            }
            .padding(.horizontal, 15)
            .frame(height: subtitle == nil ? 53 : 58)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }
}

struct MembersScreen: View {
    let people: any PeopleSource
    let group: SharingGroup
    @State var question: Question?
    @Environment(\.openRoute) private var open
    @Environment(\.showGroup) private var showGroup
    @Environment(\.comesLater) private var comesLater

    private let quiet = Color(hex: 0x61677A)

    var body: some View {
        let others = people.people(in: group.id)
        Group {
            if others.isEmpty { empty } else {
                GroupSettingsPage(people: people, group: group, title: "Members", detail: group.members) {
                    VStack(spacing: 0) {
                        list(others).padding(.top, 11)
                        VStack(spacing: 0) {
                            action("shield", "Member permissions", "Choose what members can see and do") { comesLater("Member permissions") }
                            Color(hex: 0xEBEDF1).frame(height: 1).padding(.leading, 54)
                            action("leave", group.leavingTitle, group.isOwner && group.isTrip ? "Stop sharing for everyone" : "Stop sharing and remove yourself",
                                   isRed: true) { question = group.leaving(people) { showGroup(nil) } }
                        }
                        .card(19, fill: Color(hex: 0xFCFCFD), border: Color(hex: 0xEBEDF1))
                        .padding(.top, 32)
                    }
                }
            }
        }
        .asks($question)
    }

    /// Nobody else, or nobody read yet. The two must not look the same.
    private var empty: some View {
        let isMissing = group.memberCount > 1
        return TitledPage(title: "Members", fill: Color(hex: 0xF7F8FA), header: .manage) {
            VStack(spacing: 15) {
                Icon(isMissing ? "wifi.off" : "people", 27, .teal).frame(width: 64, height: 64).background(Color.mint, in: .circle)
                Text(isMissing ? "Couldn’t load members" : "No other members yet").inter(23, 730, line: 30, tracking: -0.575)
                Text(isMissing ? "Check your connection and try again." : group.isOwner ? "Invite someone to join your group."
                     : "Whoever started the group can invite people.")
                    .inter(15, 460, Color(hex: 0x656C80), line: 20, wraps: true).multilineTextAlignment(.center)
                if isMissing || group.isOwner {
                    Button { if isMissing { Task { await people.refresh() } } else { open(.page(.invite)) } } label: {
                        Text(isMissing ? "Try again" : "Invite members").inter(15, 650, .white, line: 20).frame(width: 220, height: 48)
                            .background(Color.teal, in: .rect(cornerRadius: 14, style: .circular))
                    }
                    .buttonStyle(PressStyle())
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 46)
            .padding(.top, 207)
        } footer: { EmptyView() }
    }

    private func list(_ others: [Person]) -> some View {
        let you = Person(id: Activities.you, name: "You", isYou: true, ownName: people.account?.name, sharing: .on, look: PersonColor.yours, isOwner: group.isOwner)
        // Whoever started the group comes first.
        let everyone = [you].filter(\.isOwner) + others.filter(\.isOwner) + [you].filter { !$0.isOwner } + others.filter { !$0.isOwner }
        return VStack(spacing: 0) {
            ForEach(everyone) { person in
                Button { tap(person) } label: {
                    row(person.name, isLast: !group.isOwner && person.id == everyone.last?.id) { Face(likeness: person.likeness, size: 38) } trailing: {
                        if person.isOwner { Text("Owner").inter(13, 600, .teal, line: 18) }
                        Icon("chevron.settings", 14, Color(hex: 0x81869A))
                    }
                }
                .buttonStyle(PressStyle())
            }
            if group.isOwner {
                Button { open(.page(.invite)) } label: {
                    row("Invite someone", isLast: true) { Icon("plus", 18).frame(width: 38, height: 38).background(Color(hex: 0xEAEDF2), in: .circle) } trailing: {}
                }
                .buttonStyle(PressStyle())
            }
        }
        .card(19, fill: Color(hex: 0xFCFCFD), border: Color(hex: 0xEBEDF1))
    }

    static func removing(_ person: Person, from group: SharingGroup, _ people: any PeopleSource) -> Question {
        Question(icon: "remove", isRed: true, title: "Remove \(person.name)?",
                 text: "\(person.name) will no longer have access to this group or its shared content.", yes: "Remove member") {
            try await people.remove(person.id, from: group.id)
        }
    }

    private func tap(_ person: Person) {
        if person.isYou { open(.page(.name)) } else if group.isOwner {
            question = Self.removing(person, from: group, people)
        } else { comesLater("Profiles") }
    }

    private func row(_ name: String, isLast: Bool, @ViewBuilder picture: () -> some View, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 14) {
            picture()
            Text(name).inter(15, 570, line: 21)
            Spacer(minLength: 0)
            HStack(spacing: 9) { trailing() }
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .frame(height: 55)
        .overlay(alignment: .bottom) { if !isLast { Color(hex: 0xEBEDF1).frame(height: 1).padding(.leading, 64) } }
        .accessibilityElement(children: .combine)
    }

    private func action(_ icon: String, _ title: String, _ detail: String, isRed: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Icon(icon, 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).inter(15, 570, isRed ? Color(hex: 0xA23F49) : .ink, line: 20)
                    Text(detail).inter(12, 450, quiet, line: 16)
                }
                Spacer(minLength: 0)
                if !isRed { Icon("chevron.settings", 14, Color(hex: 0x81869A)) }
            }
            .padding(.horizontal, 16)
            .frame(height: 65.5)
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// The head that all of a group's settings share: its name, its people, and what the page is for.
struct GroupSettingsPage<Content: View>: View {
    let people: any PeopleSource
    let group: SharingGroup
    let title: String
    let detail: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    RoundButton(icon: "back.settings", label: "Back", iconSize: 22, fill: .white) { dismiss() }.offset(x: 18, y: 24)
                    VStack(spacing: 21) {
                        Text(group.name).inter(18, 650, line: 25).frame(maxWidth: .infinity)
                        FaceStack(people: Array(people.likenesses(in: group.id).prefix(4)), size: 36, step: 28, border: 2,
                                  borderColor: Color(hex: 0xFCFCFD))
                    }
                    .padding(.top, 35)
                }
                .frame(height: 130, alignment: .top)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).inter(28, 650, line: 35, tracking: -0.7).padding(.leading, 6).accessibilityAddTraits(.isHeader)
                        Text(detail).inter(15, 450, Color(hex: 0x61677A), line: 21).padding(.leading, 6).padding(.top, 6)
                        content
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.top, stage.top)
            .ignoresSafeArea()
        }
        .page(Color(hex: 0xF5F5F8))
    }
}

/// How much of your past this group can look back on.
struct SharedHistoryScreen: View {
    let people: any PeopleSource
    let group: SharingGroup
    @State private var problem: String?
    @State private var isWorking = false
    @Environment(\.openRoute) private var open
    @Environment(\.comesLater) private var comesLater

    private let quiet = Color(hex: 0x61677A)
    private static let choices: [(Int?, String)] = [(1, "Last 24 hours"), (7, "Last 7 days"), (30, "Last 30 days"), (nil, "Everything shared")]

    var body: some View {
        let isOn = group.historyDays != 0
        GroupSettingsPage(people: people, group: group, title: "Activity & History", detail: "Choose what this group can see.") {
            section("REAL-TIME", top: 22.5)
            card("access.arrow", "Current location", "Change this in Location Sharing") { open(.sharing) } trailing: {
                Text(people.isSharing(with: group.id) ? "On" : "Paused").inter(13, 600, .teal, line: 18)
                Icon("chevron.settings", 14, Color(hex: 0x81869A))
            }
            section("RECENT ACTIVITY", top: 28)
            card("row.route", "Today’s activity", "Share today’s trips and place visits") { save(isOn ? 0 : 7) } trailing: { toggle(isOn) }
                .accessibilityValue(isOn ? "On" : "Off")
            section("HISTORY", top: 28)
            Menu {
                ForEach(Self.choices, id: \.1) { days, name in Button(name) { save(days) } }
            } label: {
                face("row.clock", "Past activity", "Choose which past days to share") {
                    Text(isOn ? Self.choices.first { $0.0 == group.historyDays }?.1 ?? "On" : "Off").inter(13, 500, quiet, line: 18)
                    Icon("chevron.settings", 14, Color(hex: 0x81869A))
                }
            }
            section("SHARED MOMENTS", top: 28)
            card("picture", "Photos and moments", "Show moments shared with this group") { comesLater("Sharing moments") } trailing: { toggle(false) }
            HStack(spacing: 16) {
                Icon("people", 21, quiet)
                Text(problem ?? "These settings only apply to \(group.name). Set preferences separately for each group.")
                    .inter(13, 470, problem == nil ? quiet : Color(hex: 0xA23F49), line: 18, wraps: true)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 72)
            .background(Color(hex: 0xEEF0F4), in: .rect(cornerRadius: 18, style: .circular))
            .padding(.top, 27)
        }
        .disabled(isWorking)
    }

    private func save(_ days: Int?) {
        isWorking = true
        problem = nil
        Task {
            do { try await people.shareHistory(days: days, with: group.id) } catch { problem = GroupProblem(any: error).message }
            isWorking = false
        }
    }

    private func section(_ name: String, top: CGFloat) -> some View {
        Text(name).inter(12, 650, quiet, line: 17, tracking: 0.95).padding(.leading, 6).padding(.top, top).padding(.bottom, 8)
    }

    private func toggle(_ isOn: Bool) -> some View {
        Capsule().fill(isOn ? Color.teal : Color(hex: 0xC4C9D1)).frame(width: 48, height: 28)
            .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(.white).frame(width: 22, height: 22).padding(3) }
            .padding(.trailing, 1)
    }

    private func card(_ icon: String, _ title: String, _ detail: String, action: @escaping () -> Void,
                      @ViewBuilder trailing: () -> some View) -> some View {
        Button(action: action) { face(icon, title, detail, trailing: trailing) }.buttonStyle(PressStyle())
    }

    private func face(_ icon: String, _ title: String, _ detail: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 16) {
            Icon(icon, 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).inter(15, 570, line: 20)
                Text(detail).inter(12, 450, quiet, line: 16)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 17)
        .frame(height: 69)
        // Laid over the row, so the line under the name keeps the width the board gives it.
        .overlay(alignment: .trailing) { HStack(spacing: 5) { trailing() }.padding(.trailing, 11) }
        .card(19, fill: Color(hex: 0xFCFCFD), border: Color(hex: 0xEBEDF1))
        .accessibilityElement(children: .combine)
    }
}
