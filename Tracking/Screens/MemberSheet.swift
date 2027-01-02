import SwiftUI

/// One person over the map, at three heights: 0 is a card, 1 is halfway, 2 fills the screen.
struct MemberSheet: View {
    struct Page: Identifiable {
        let id: Int
        let person: Person
        let presence: Presence
    }

    let progress: CGFloat
    let pagePosition: CGFloat
    let current: Page
    let pages: [Page]
    let stage: Stage
    let activities: Activities
    let group: SharingGroup.ID
    let now: Date
    let isConnected: Bool
    let reportScrollTop: (Int, Bool) -> Void
    let toggle: () -> Void
    let openDay: (Person) -> Void
    let open: (ActivityItem) -> Void
    let directions: () -> Void
    let back: () -> Void
    let page: (Int) -> Void
    let pan: SheetPan
    @Environment(\.comesLater) private var comesLater
    @Environment(\.dynamicTypeSize) private var textSize
    @AccessibilityFocusState(for: .voiceOver) private var focusedMember: Int?
    @State private var railHeight: CGFloat = 0

    /// A value at each of the three heights.
    private func at(_ card: CGFloat, _ middle: CGFloat, _ detail: CGFloat) -> CGFloat {
        progress < 1 ? mix(card, middle, progress) : mix(middle, detail, progress - 1)
    }

    private var top: CGFloat { at(stage.memberCard, stage.memberMiddle, stage.memberDetail) }
    private var left: CGFloat { MapStyleTokens.cardInset }
    private var width: CGFloat { stage.size.width - left * 2 }
    private var stride: CGFloat { Self.stride(stage) }
    private var footerClearance: CGFloat { max(stage.size.height - stage.memberBar, railHeight) }

    static func stride(_ stage: Stage) -> CGFloat {
        stage.size.width - MapStyleTokens.cardInset * 2 + MapStyleTokens.pageGutter
    }

    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        let _ = DemoCameraTrace.evaluated(.memberSheet)
        #endif
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(pages) { item in
                    let active = item.id == current.id
                    sheet(item, active: active)
                        .offset(x: left + (CGFloat(item.id) - pagePosition) * stride)
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                }
            }
            .frame(width: stage.size.width, height: max(0, stage.size.height - footerClearance - top), alignment: .topLeading)
            .background { Color.clear.contentShape(.rect) }
            .contentShape(.rect)
            .gesture(pan)
            .offset(y: top)
            if textSize >= .xxxLarge {
                bar.frame(width: stage.size.width, height: stage.size.height, alignment: .bottom)
            } else {
                bar.offset(y: stage.memberBar)
            }
        }
        .frame(width: stage.size.width, height: stage.size.height, alignment: .topLeading)
        .onChange(of: current.id) { old, next in
            if focusedMember == old { focusedMember = next }
        }
        .accessibilityAction(.escape, back)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: Design.Radius.member, topTrailingRadius: Design.Radius.member)
    }

    private func sheet(_ item: Page, active: Bool) -> some View {
        let openness = max(0, progress - 1)
        let person = item.person
        let place = person.position.flatMap { position in
            activities.people.places(in: group).first { $0.contains(position.point) }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                MemberSummary(person: person, presence: item.presence, expanded: openness, now: now, place: place,
                              showsLocalTime: textSize.isAccessibilitySize && isConnected && active,
                              directions: active ? directions : nil) {
                    title(item, active: active)
                }
                .padding(.horizontal, 10)
                MemberActivityList(person: person, activities: activities, group: group, now: now, expanded: progress > 1.5,
                                   openDay: { openDay(person) }, open: open)
                    .padding(.horizontal, 10)
                    .padding(.top, progress > 1.5 ? Design.Space.sm : 0)
                    .opacity(at(0, 1, 1))
                    .accessibilityHidden(progress < 1)
                Color.clear.frame(height: footerClearance + Design.Space.xl)
            }
        }
        .scrollDisabled(progress < 2)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 } action: { reportScrollTop(item.id, $1) }
        .frame(width: width, height: max(1, stage.size.height - top))
        .clipShape(shape)
        .background { shape.fill(Design.Palette.canvas).raised(.member) }
        .overlay(alignment: .top) {
            Button(action: toggle) {
                ZStack(alignment: .top) {
                    Capsule().fill(Color.grabber).frame(width: Design.Size.grip.width, height: Design.Size.grip.height)
                        .padding(.top, 11).opacity(1 - openness)
                    Avatar(look: person.look, size: 54).padding(3)
                        .background(Design.Palette.avatarKeyline, in: .circle).raised(.float)
                        .offset(y: -Design.Size.memberPortraitOverhang).opacity(openness)
                }
                .frame(width: 90, height: 44, alignment: .top)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(progress < 2 ? "Show the day" : "Show the map")
        }
        .accessibilityElement(children: .contain)
    }

    private func title(_ item: Page, active: Bool) -> some View {
        Text(item.person.name).type(.name, wraps: textSize >= .xxxLarge)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(active ? "member-name" : "")
        .accessibilityHidden(!active)
        .accessibilityFocused($focusedMember, equals: item.id)
        .accessibilityActions {
            if active, pages.count > 1 {
                Button("Next member") { page(1) }
                Button("Previous member") { page(-1) }
            }
        }
    }

    private var bar: some View {
        let live = current.presence.tag == nil && current.person.position != nil
        return MemberActionRail(bottom: stage.bottom, showsActions: live, expanded: progress > 1.5,
                                call: { comesLater("Calls") }, message: { comesLater("Messages") },
                                day: { openDay(current.person) }, map: toggle, directions: directions, back: back)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                if textSize >= .xxxLarge { railHeight = $0 }
            }
    }
}
