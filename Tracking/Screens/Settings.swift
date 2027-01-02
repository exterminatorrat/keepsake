import SwiftUI

/// The first page: who can see you, then one short section for each thing you can change.
struct SettingsHome: View {
    let sharing: YourSharing
    let group: SharingGroup
    /// No other page lies over it.
    let isFront: Bool
    let close: () -> Void
    @Environment(\.openRoute) private var open

    private var people: any PeopleSource { sharing.people }
    private var isAlone: Bool { people.groups.isEmpty }

    var body: some View {
        let reach = sharing.reach
        SettingsPageView(title: "Settings", scrolledTitle: reach.sentence, close: close) {
            head(reach)
            let gap: CGFloat = hasButton(reach) ? 24 : 28
            if isAlone {
                SettingsSection(title: "Your groups", top: gap) {
                    SettingsRow("set.invite", "New group") { open(.entry(.create)) }
                    SettingsRow("hash", "Join with a code", hasLine: false) { open(.entry(.join)) }
                }
            } else {
                SettingsSection(title: group.name, top: gap) {
                    SettingsRow("set.sharing", "Location sharing", value: sharing.value(group.id)) { open(.settings(.sharing(group.id))) }
                    SettingsRow("set.history", "Activity and history", value: SettingsValue(SharedDays.title(group.historyDays))) {
                        open(.settings(.history(group.id)))
                    }
                    SettingsRow("set.members", "Group and members", value: SettingsValue("\(people.facts(group).people)"), hasLine: false) {
                        open(.settings(.group(group.id)))
                    }
                }
            }
            let others = people.groups.filter { $0.id != group.id }
            if !others.isEmpty {
                SettingsSection(title: "Other groups", top: gap) {
                    ForEach(others) { other in
                        SettingsRow(title: other.name, value: SettingsValue(sharing.isOn(other.id) ? "Sharing" : "Paused"), inset: 16, hasLine: other.id != others.last?.id,
                                    action: { open(.settings(.group(other.id))) }) { EmptyView() } extra: {
                            FaceStack(people: people.people(in: other.id).prefix(2).map(\.likeness), size: 36, step: 28, border: 2).padding(.vertical, -4).padding(.trailing, -2)
                        }
                    }
                }
            }
            SettingsSection(title: "You", top: gap) {
                if let you = people.account {
                    SettingsRow(title: you.name, detail: Self.breaking(you.email), height: 64, action: { open(.settings(.account)) }) { Face(likeness: people.yourLikeness, size: 32) }
                }
                SettingsRow("set.phone", "iPhone location access", value: sharing.accessValue, hasLine: false) { open(.settings(.access)) }
            }
        }
        // A page that is covered holds its animations until someone touches it again, so what changed there has to be done at once.
        .animation(isFront ? .easeOut(duration: 0.2) : nil, value: reach)
    }

    /// A long address goes on in the next line before its "@", not in the middle of a word.
    static func breaking(_ email: String) -> String { email.replacingOccurrences(of: "@", with: "\u{200B}@") }

    private func hasButton(_ reach: Reach) -> Bool { sharing.access != .always && reach.picture != .paused }

    private func head(_ reach: Reach) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ZStack {
                    switch reach.picture {
                    case .faces: WideFaces(people: sharing.watchers, count: reach.count)
                    case .paused: Face(likeness: people.yourLikeness, size: 48, isDashed: true, badge: .paused)
                    case .needsAccess: Face(likeness: people.yourLikeness, size: 48, isDashed: true, badge: .needsAccess)
                    }
                }
                .frame(height: 48)
                Text(reach.sentence).inter(28, 700, line: 34, tracking: -0.62, wraps: true).padding(.top, 12)
                if let line = reach.line { Text(line).inter(15, 400, .second, line: 20, tracking: -0.17, wraps: true).padding(.top, 4) }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(reach))
            .accessibilityAddTraits(.isHeader)
            if hasButton(reach) {
                Button { open(.settings(.access)) } label: {
                    HStack(spacing: 8) {
                        Text(sharing.access == .off ? "iPhone location access is off" : "Only while Keepsake is open")
                            .inter(17, 600, .warning, line: 22, tracking: -0.19, wraps: true).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Icon("set.chevron", 16, .warning)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(minHeight: 50)
                    .background(Color(hex: 0xFDF1DF), in: .rect(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(PressStyle())
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }
        }
        .padding(.top, 12)
    }

    private func spoken(_ reach: Reach) -> String {
        let names = reach.picture == .faces ? sharing.watchers.map(\.name) : []
        let list = names.isEmpty ? "" : ": " + names.joined(separator: ", ")
        return reach.sentence + list + (reach.line.map { ". \($0)" } ?? "")
    }
}
