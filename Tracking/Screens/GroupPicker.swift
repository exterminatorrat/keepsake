import SwiftUI

/// All your groups. Grows out of the group's name, and the map stays where it is behind it.
struct GroupPicker: View {
    let stage: Stage
    let people: any PeopleSource
    let group: SharingGroup
    let isDark: Bool
    let growth: Growth
    let open: (EntryStep) -> Void
    let choose: (SharingGroup.ID) -> Void

    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .body) private var wordScale = 1.0
    @State private var natural: CGFloat = 527
    @State private var scrolled: CGFloat = 0
    /// Said in the line under the name, for a tap that needs a connection.
    @State private var needsConnection = false
    @State private var said: Task<Void, Never>?

    private static let top: CGFloat = 164
    private static let bar: CGFloat = 72

    private var now: Date { people.now ?? .now }
    private var isOffline: Bool { if case .offline = people.sync { true } else { false } }
    private var others: [SharingGroup] {
        GroupsOpened.sort(people.groups.filter { $0.id != group.id }, opened: Demo.isOn ? [] : GroupsOpened.saved())
    }

    var body: some View {
        let width = stage.size.width - 32, name = GroupName.width(group.name, scale: wordScale)
        let most = stage.tabBar - 12 - stage.controls
        let isLarge = type.isAccessibilitySize, isLong = natural > most
        let folded = isLong && !isLarge ? min(Self.top - Self.bar, max(0, scrolled)) : 0
        GrowingCard(
            growth: growth, from: CGRect(x: (stage.size.width - name) / 2, y: stage.controls, width: name, height: Stage.control),
            to: CGRect(x: 16, y: stage.controls, width: width, height: min(natural, most)),
            radius: 28, fill: isDark ? .night : .white, dim: 0.14, hasList: isLong
        ) { part in
            PickerHead(part: part, name: group.name, isDark: isDark, closed: name, open: width, lift: 2 * folded / (Self.top - Self.bar)) { growth.close() }
                .offset(y: isLarge ? -max(0, scrolled) : 0)
        } content: {
            if isLong, isLarge {
                ScrollView { everything }.scrollIndicators(.hidden)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scrolled = y }
            } else if isLong {
                long(folded: folded, height: most)
            } else {
                everything.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { natural = $0 }
            }
        }
        // A card that is too long for the screen is still measured, for when a group goes.
        .background { if isLong { everything.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { natural = $0 }.hidden().accessibilityHidden(true) } }
        .task { await people.lookAround() }
    }

    // MARK: Layouts

    private var everything: some View {
        VStack(spacing: 0) {
            current(folded: 0)
            if !others.isEmpty {
                line.padding(.horizontal, 16)
                rows
            }
            buttons.padding(.top, others.isEmpty ? 4 : 8)
        }
        .frame(width: stage.size.width - 32)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The open group becomes a bar, the two buttons stay, and the rest goes by between them.
    private func long(folded: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            ScrollView {
                rows.padding(.top, Self.top + 1)
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scrolled = y }
            .padding(.bottom, 82)
            current(folded: folded)
                .frame(height: Self.top - folded, alignment: .top)
                .clipped()
                .background(.white)
                .overlay(alignment: .bottom) { line.padding(.horizontal, folded > 1 ? 0 : 16).offset(y: 1) }
                .gesture(growth.finger(length: height - Stage.control))
            VStack(spacing: 0) {
                line
                buttons.padding(.top, 15)
            }
            .background(.white)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: height)
    }

    private var line: some View { Color.hairline.frame(height: 1) }

    // MARK: The open group

    private func current(folded: CGFloat) -> some View {
        let part = folded / (Self.top - Self.bar), facts = people.facts(group)
        return VStack(alignment: .leading, spacing: 0) {
            // The name itself travels here from the button.
            Color.clear.frame(height: 28 * min(1.3, max(0.9, wordScale)))
            Group {
                if needsConnection {
                    Text("You need a connection for this.").inter(15, 500, .warning, line: 20, tracking: -0.17)
                } else if isOffline {
                    Text(facts.lastAnswer.map { "Offline, last update \($0)" } ?? "Offline").inter(15, 500, .warning, line: 20, tracking: -0.17)
                } else if group.id == Activities.you {
                    Text("Nobody else sees your map").inter(15, 400, .second, line: 20, tracking: -0.17)
                } else {
                    StatusLine(facts: facts)
                }
            }
            .padding(.trailing, 48)
            faces.padding(.top, 14).opacity(1 - part * 1.6).offset(y: -folded * 0.5)
        }
        .padding(.top, 14 - 2 * part)
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .onTapGesture { growth.close() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(facts.spoken(group.name))
        .accessibilityAddTraits([.isHeader, .isSelected])
    }

    private var faces: some View {
        let all = PickerPerson.inOrder(people.people(in: group.id), you: people.yourLikeness, youShare: people.isSharing(with: group.id), now: now)
        let shown = all.count > 6 ? Array(all.prefix(5)) : all
        let discs = CGFloat(all.count > shown.count ? shown.count + 1 : shown.count)
        // On a narrow phone they stand a little closer, so that the row ends where the lines under it do.
        let room = (stage.size.width - 64 - 48 * discs) / max(1, discs - 1)
        return HStack(alignment: .top, spacing: min(10, room)) {
            ForEach(shown) { person in
                VStack(spacing: 6) {
                    Face(likeness: person.likeness, size: 48, ring: person.isPaused ? .inside : .none)
                    Text(person.name).inter(13, 500, person.isPaused ? .second : .ink, line: 18, tracking: -0.14)
                }
                .frame(width: 48)
            }
            if all.count > shown.count { MoreFaces(count: all.count - shown.count, size: 48).frame(width: 48) }
        }
    }

    // MARK: The others

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(others) { group in
                Button { tap(group) } label: {
                    PickerRow(group: group, facts: people.facts(group), people: people.people(in: group.id), now: now, isStacked: type.isAccessibilitySize)
                }
                .buttonStyle(RowPress(inset: 16, hasLine: group.id != others.last?.id))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(people.facts(group).spoken(group.name))
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    private func tap(_ group: SharingGroup) {
        if isOffline, !people.knows(group.id) { return sayOffline() }
        choose(group.id)
    }

    private func sayOffline() {
        withAnimation(.easeOut(duration: 0.15)) { needsConnection = true }
        AccessibilityNotification.Announcement("You need a connection for this.").post()
        said?.cancel()
        said = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.15)) { needsConnection = false } }
        }
    }

    private var buttons: some View {
        let layout = type > .xxLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            button("plus.small", "New group", .create)
            button("hash", "Join with a code", .join)
        }
        .padding([.horizontal, .bottom], 16)
    }

    private func button(_ icon: String, _ title: String, _ page: EntryStep) -> some View {
        let color = isOffline ? Color(hex: 0x8D90A0) : .ink
        return Button { if isOffline { sayOffline() } else { open(page) } } label: {
            HStack(spacing: 6) {
                Icon(icon, 18, color)
                Text(title).inter(15, 600, color, line: 20, tracking: -0.17).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.soft, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

/// The name and its arrow on their way from the button into the card.
private struct PickerHead: View {
    let part: CGFloat
    let name: String
    let isDark: Bool
    let closed: CGFloat
    let open: CGFloat
    /// The open group's bar sits a little higher than the group itself.
    let lift: CGFloat
    let close: () -> Void

    var body: some View {
        let width = closed + (open - closed) * part, small: CGFloat = 17 / 22
        let scale = small + (1 - small) * part
        let color = (isDark ? Color.white : .ink).mix(with: .ink, by: min(1, part * 3))
        let middle = 22 + (28 - 22) * part - lift
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .leading) {
                // The button's letters are a little thinner than the card's.
                Text(name).inter(22, 600, color, line: 28, tracking: -0.25).frame(width: (closed - 60) / small + 1, alignment: .leading).opacity(1 - part * 4)
                Text(name).inter(22, 700, color, line: 28, tracking: -0.4).frame(width: open - 76, alignment: .leading).opacity(part * 4)
            }
            .fixedSize()
            .scaleEffect(scale, anchor: .leading)
            .frame(height: 28, alignment: .leading)
            .offset(x: 20 - 4 * part, y: middle - 14)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            Button(action: close) {
                Icon("fold", 16 + 2 * part, color).scaleEffect(y: 1 - 2 * part).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Close")
            .position(x: width - 24 - part, y: 22 + (38 - 22) * part - lift)
        }
        .frame(width: max(0, width), height: 60, alignment: .topLeading)
    }
}

/// What a group is up to, in one line.
private struct StatusLine: View {
    let facts: GroupFacts

    var body: some View {
        HStack(spacing: 6) {
            if facts.isPaused { PauseMark().frame(width: 14, height: 14) }
            Text(facts.line).inter(15, facts.isPaused ? 500 : 400, facts.isPaused ? .ink : .second, line: 20, tracking: -0.17)
                .contentTransition(.opacity)
        }
        .animation(.easeOut(duration: 0.2), value: facts)
    }
}

private struct PauseMark: View {
    var body: some View {
        HStack(spacing: 3.4) { ForEach(0..<2, id: \.self) { _ in Capsule().fill(Color.ink).frame(width: 1.8, height: 8.4) } }.accessibilityHidden(true)
    }
}

/// Someone in the list, in the same order as in the panel under it.
struct PickerPerson: Identifiable {
    let id: UUID
    let name: String
    let likeness: Likeness
    let isPaused: Bool

    @MainActor static func inOrder(_ people: [Person], you: Likeness?, youShare: Bool = true, now: Date) -> [PickerPerson] {
        let all = people.inOrder(now: now).map { PickerPerson(id: $0.id, name: $0.name, likeness: $0.likeness, isPaused: $0.sharing == .paused) }
        let yours = you.map { [PickerPerson(id: Activities.you, name: "You", likeness: $0, isPaused: !youShare)] } ?? []
        return all + yours
    }
}

/// How many more there are than fit, as one more disc.
struct MoreFaces: View {
    let count: Int
    let size: CGFloat

    var body: some View {
        Text("+\(count)").inter(15, 600, line: 20, tracking: -0.17).minimumScaleFactor(0.7)
            .frame(width: size, height: size)
            .background(.white, in: .circle)
            .overlay(Circle().strokeBorder(Color.grabber, lineWidth: 1.5))
            .accessibilityHidden(true)
    }
}

private struct PickerRow: View {
    let group: SharingGroup
    let facts: GroupFacts
    let people: [Person]
    let now: Date
    let isStacked: Bool

    var body: some View {
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name).inter(17, 600, line: 22, tracking: -0.19, wraps: true).lineLimit(3).multilineTextAlignment(.leading)
                StatusLine(facts: facts)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            faces
        }
        .padding(.vertical, 12)
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .frame(minHeight: 72)
    }

    @ViewBuilder private var faces: some View {
        let all = PickerPerson.inOrder(people, you: nil, now: now), shown = all.count > 3 ? Array(all.prefix(2)) : all
        if !all.isEmpty {
            HStack(spacing: -10) {
                ForEach(shown) { person in
                    Face(likeness: person.likeness, size: 40, ring: person.isPaused ? .inside : .none).padding(2).background(.white, in: .circle)
                }
                if all.count > shown.count { MoreFaces(count: all.count - shown.count, size: 40).padding(2).background(.white, in: .circle) }
            }
            .fixedSize()
            .transition(.opacity)
        }
    }
}

/// A whole row answers from edge to edge, and takes the lines above and below it along.
struct RowPress: ButtonStyle {
    /// Where the line under the row starts.
    let inset: CGFloat
    var end: CGFloat = 16
    let hasLine: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect)
            .frame(maxWidth: .infinity)
            .background { if configuration.isPressed { Color(hex: 0xF4F5F8).padding(.top, -1) } }
            .overlay(alignment: .bottom) {
                if hasLine, !configuration.isPressed { Color.hairline.frame(height: 1).padding(.leading, inset).padding(.trailing, end) }
            }
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
