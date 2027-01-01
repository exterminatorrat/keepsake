import SwiftUI

/// Every group you share with, under its name at the top of the map.
struct GroupPicker: View {
    let groups: [SharingGroup]
    /// A few of each group, in the same order.
    let people: [[Likeness]]
    let selected: SharingGroup.ID
    let open: (GroupPage) -> Void
    let choose: (SharingGroup.ID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                Button { choose(group.id) } label: {
                    HStack(spacing: 5) {
                        FaceStack(people: people[index], size: 23, step: 12)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.name).inter(11.8, 660, Color(hex: 0x344360))
                            Text(group.members).inter(10.4, 520, Color(hex: 0x788596))
                        }
                        Spacer(minLength: 0)
                        if group.id == selected {
                            Icon("check", 15, .teal).frame(width: 18, height: 18).background(Color.mint, in: .circle)
                        }
                    }
                    .frame(height: 44)
                    .overlay(alignment: .bottom) { Color(hex: 0xE1ECE9).frame(height: 1) }
                    .frame(height: 45)
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(group.id == selected ? .isSelected : [])
            }
            action("plus", "Create group", .create).padding(.top, 8)
            action("join", "Join group", .join)
        }
        .padding(.top, 1.5)
        .padding(.horizontal, 9)
        .frame(width: 182, height: 76 + 45 * CGFloat(groups.count), alignment: .top)
        .background(Color.surface, in: .rect(cornerRadius: 22, style: .circular))
        .shade(0x1A1D2F, 0.1, y: 5, blur: 17)
    }

    private func action(_ icon: String, _ name: String, _ page: GroupPage) -> some View {
        Button { open(page) } label: {
            HStack(spacing: 13) {
                Icon(icon, 18, Color(hex: 0x3E4C65))
                Text(name).inter(11.7, 650, Color(hex: 0x344360))
                Spacer(minLength: 0)
            }
            .padding(.leading, 3)
            .frame(height: 30)
        }
        .buttonStyle(PressStyle())
    }
}
