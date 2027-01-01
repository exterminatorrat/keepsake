import SwiftUI
import UIKit

enum GroupPage: Hashable {
    /// Someone without any group yet.
    case start
    case create, join, invite, name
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
                    open(.settings(.sharing(group.id)))
                }
            }
            .padding(.horizontal, 24)
        }
    }
}
