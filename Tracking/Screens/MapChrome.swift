import SwiftUI

/// Settings, the group and the bell, over the group's map.
struct HomeTop: View {
    let stage: Stage
    let groups: [SharingGroup]
    /// A few of each group, in the same order.
    let people: [[Likeness]]
    let group: SharingGroup
    @Binding var choosing: Bool
    let motion: Animation
    let settings: () -> Void
    let open: (GroupPage) -> Void
    let choose: (SharingGroup.ID) -> Void
    @Environment(\.comesLater) private var comesLater

    var body: some View {
        ZStack(alignment: .top) {
            HStack(spacing: 8) {
                MapButton(icon: "gear.fill", label: "Settings", action: settings)
                Button { withAnimation(motion) { choosing.toggle() } } label: {
                    HStack(spacing: 6) {
                        Text(group.name).inter(17, 620, line: 22, tracking: -0.25)
                        Icon("chevron.down", 16, .second).rotationEffect(.degrees(choosing ? 180 : 0))
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 14)
                    .frame(height: Stage.control)
                    .background(.white, in: .capsule)
                    .floats()
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(group.name), choose a group")
                .frame(maxWidth: .infinity)
                MapButton(icon: "bell", label: "Notifications") { comesLater("Notifications") }
            }
            .padding(.horizontal, 16)
            if choosing {
                GroupPicker(groups: groups, people: people, selected: group.id, open: open, choose: choose)
                    .padding(.top, Stage.control + 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity)
        .offset(y: stage.controls)
    }
}

/// The way back, and what time it is where they are.
struct PersonTop: View {
    let stage: Stage
    let person: Person
    let now: Date
    let back: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            MapButton(icon: "back", label: "Back to map", action: back).padding(.leading, 16)
            if !person.isYou, person.isLive(now: now), person.timeZone.secondsFromGMT(for: now) != TimeZone.current.secondsFromGMT(for: now) {
                HStack(spacing: 8) {
                    Icon("clock", 17)
                    Text("\(Words.time(now, person.timeZone)) · \(Words.offset(person.timeZone, at: now))").inter(13, 640, line: 18)
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(.white, in: .capsule)
                .floats()
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(Words.time(now, person.timeZone)) for \(person.name)")
            }
        }
        .offset(y: stage.controls)
    }
}

/// The two buttons that ride above the panel's edge: where you are, and what the map looks like.
struct MapButtons: View {
    nonisolated static let gap: CGFloat = 12
    let satellite: Bool
    let locate: () -> Void
    let change: () -> Void

    var body: some View {
        VStack(spacing: Self.gap) {
            MapButton(icon: "locate", label: "Show where you are", action: locate)
            MapButton(icon: "map", label: satellite ? "Show the street map" : "Show satellite pictures", action: change)
        }
        .padding(.trailing, 16)
        .padding(.bottom, Self.gap)
    }
}
