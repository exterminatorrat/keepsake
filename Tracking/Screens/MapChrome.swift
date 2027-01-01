import SwiftUI

/// Settings, the group and the bell, over the group's map.
struct HomeTop: View {
    let stage: Stage
    let groups: [SharingGroup]
    let looks: [[Int]]
    let group: SharingGroup
    @Binding var choosing: Bool
    let motion: Animation
    let settings: () -> Void
    let open: (GroupPage) -> Void
    let choose: (SharingGroup.ID) -> Void
    @Environment(\.comesLater) private var comesLater

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                RoundButton(icon: "gear.fill", label: "Settings", iconSize: 23, action: settings)
                Spacer()
                RoundButton(icon: "bell", label: "Notifications") { comesLater("Notifications") }
                    .overlay(alignment: .topLeading) {
                        // Nothing sends notifications yet, so nothing may claim to be unread.
                        if Demo.isOn { Circle().fill(Color(hex: 0xF05147)).strokeBorder(.white, lineWidth: 1).frame(width: 11, height: 11).offset(x: 34, y: 5) }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.top, 28)
            Button { withAnimation(motion) { choosing.toggle() } } label: {
                HStack(spacing: 14) {
                    Text(group.name).inter(15.5, 650)
                    Icon("chevron.down", 19, .teal).rotationEffect(.degrees(choosing ? 180 : 0))
                }
                .frame(width: 182, height: 46)
                .background(Color.surface, in: .capsule)
                .shade(0x1A1D2F, 0.1, y: 5, blur: 17)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("\(group.name), choose a group")
            .frame(maxWidth: .infinity)
            .padding(.top, 29)
            if choosing {
                GroupPicker(groups: groups, looks: looks, selected: group.id, open: open, choose: choose)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 85)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
        .offset(y: stage.top)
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
            RoundButton(icon: "back", label: "Back to map", iconSize: 21, action: back)
                .padding(.leading, 16)
                .padding(.top, 28)
            if !person.isYou, person.isLive(now: now), person.timeZone.secondsFromGMT(for: now) != TimeZone.current.secondsFromGMT(for: now) {
                HStack(spacing: 8) {
                    Icon("clock", 17)
                    Text("\(Words.time(now, person.timeZone)) · \(Words.offset(person.timeZone, at: now))").inter(12.4, 710)
                }
                .padding(.horizontal, 9)
                .frame(height: 37)
                .card(15, fill: .surface, border: Color(hex: 0xEDEDF2))
                .shade(0x1A1D2F, 0.09, y: 3, blur: 11)
                .frame(maxWidth: .infinity)
                .padding(.top, 33.5)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(Words.time(now, person.timeZone)) for \(person.name)")
            }
        }
        .offset(y: stage.top)
    }
}

/// The two buttons that ride on the panel's edge.
struct MapButtons: View {
    let satellite: Bool
    let locate: () -> Void
    let change: () -> Void

    var body: some View {
        VStack(spacing: 9) {
            RoundButton(icon: "locate", label: "Show where you are", iconSize: 24, size: 52, action: locate)
            RoundButton(icon: "layers", label: satellite ? "Show the street map" : "Show satellite pictures", iconSize: 24, size: 52, action: change)
        }
        .padding(.trailing, 16)
        .padding(.bottom, 10)
    }
}
