import SwiftUI

/// What a finger does to the strip and the rows, which faces and names follow from where they are.
@Observable @MainActor
final class GroupHand {
    /// How far the strip was pulled sideways.
    fileprivate(set) var x: CGFloat = 0
    /// Whoever lies under the finger.
    var pressed: Person.ID?
}

/// The facts under the faces at the panel's lowest height, and where a finger finds the people.
/// Faces and names are in `FaceLayer`, because they go on into the rows.
struct StripLayer: View {
    let plan: GroupPlan
    let rows: [GroupRow]
    let hand: GroupHand
    let select: (Person) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: plan.stripWidth, height: 1)
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Button { select(row.person) } label: { cell(row, index) }
                        .buttonStyle(RowPressStyle(id: row.id, hand: hand))
                        .accessibilityLabel(row.spoken)
                        .accessibilityIdentifier("person-\(row.person.name)")
                        .offset(x: plan.face(index, .low).x - (plan.isPair ? 0 : (plan.stripPitch - GroupPlan.stripFace) / 2))
                }
            }
            .frame(width: plan.stripWidth, height: height, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(plan.stripWidth <= plan.width)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { _, x in hand.x = x }
        .frame(height: height)
        .offset(y: plan.stripTop)
    }

    private var height: CGFloat { plan.isPair ? GroupPlan.stripFace : GroupPlan.stripFace + 8 + 38 * plan.stripScale }

    private func cell(_ row: GroupRow, _ index: Int) -> some View {
        let size = (plan.isPair ? 15.0 : 13) * plan.stripScale / plan.scale
        return Text(row.fact.short).inter(size, row.fact.isWarning ? 500 : 400, row.fact.isWarning ? .warning : .second, line: size + 5)
            .minimumScaleFactor(0.85)
            .modifier(ShownInStrip(plan: plan, index: index, hand: hand))
            .padding(.top, plan.isPair ? 29 : GroupPlan.stripFace + 8 + 20 * plan.stripScale)
            .padding(.leading, plan.isPair ? 70 : 0)
            .frame(width: plan.isPair ? plan.stripPitch - 16 : plan.stripPitch, height: height, alignment: plan.isPair ? .topLeading : .top)
            .contentShape(.rect)
    }
}

/// Nobody is named before half of their face is on screen.
private struct ShownInStrip: ViewModifier {
    let plan: GroupPlan
    let index: Int
    let hand: GroupHand

    func body(content: Content) -> some View {
        let middle = plan.face(index, .low).x + GroupPlan.stripFace / 2 - hand.x
        let isShown = (0...plan.width).contains(middle)
        content.animation(.easeOut(duration: 0.12)) { $0.opacity(isShown ? 1 : 0) }
    }
}

/// One set of faces and names for every height. Each only moves and shrinks on its way between the strip and its row.
struct FaceLayer: View {
    let plan: GroupPlan
    let rows: [GroupRow]
    /// How wide the names are in their rows.
    let names: [CGFloat]
    let ride: PanelRide
    let hand: GroupHand

    var body: some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            ZStack(alignment: .topLeading) {
                Face(likeness: row.person.likeness, size: GroupPlan.stripFace).modifier(face(index))
                if row.fact.isDashed { RidingRing(ride: ride, color: row.person.color.ink).modifier(ringRide(index)) }
                if let badge = row.fact.badge {
                    BadgeView(badge: badge, color: row.person.color.ink).modifier(badgeRide(index))
                }
            }
            .modifier(Dimmed(id: row.id, hand: hand))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // Names lie over every face, because some cross on the way.
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            Text(row.person.name).inter(17, 600, line: 22, tracking: -0.2).fixedSize()
                .modifier(NameInStrip(plan: plan, index: index, hand: hand, ride: ride))
                .modifier(name(index))
                .modifier(Dimmed(id: row.id, hand: hand))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func face(_ index: Int) -> Riding { Self.face(index, plan, ride, hand) }

    static func face(_ index: Int, _ plan: GroupPlan, _ ride: PanelRide, _ hand: GroupHand) -> Riding {
        Riding(ride: ride, low: plan.face(index, .low), middle: plan.face(index, .middle), full: plan.face(index, .full),
               scale: (1, GroupPlan.face / GroupPlan.stripFace), strip: hand, reach: GroupPlan.stripFace + 6, width: plan.width)
    }

    /// The dashes go along with their face and change their size by themselves. As a part of the face they held it back:
    /// it stayed behind at its row, out of sight, while everyone else came down into the strip.
    private func ringRide(_ index: Int) -> Riding {
        Riding(ride: ride, low: plan.face(index, .low), middle: plan.face(index, .middle), full: plan.face(index, .full),
               strip: hand, reach: GroupPlan.stripFace + 6, width: plan.width)
    }

    /// Badges keep their size, so each goes its own way.
    private func badgeRide(_ index: Int) -> Riding {
        func corner(_ stop: Panel.Stop) -> CGPoint {
            let face = plan.face(index, stop), middle = Face.badge(stop == .low ? GroupPlan.stripFace : GroupPlan.face)
            return CGPoint(x: face.x + middle.x - 13, y: face.y + middle.y - 13)
        }
        return Riding(ride: ride, low: corner(.low), middle: corner(.middle), full: corner(.full), strip: hand, reach: 26, width: plan.width + 50)
    }

    private func name(_ index: Int) -> Riding {
        let width = names[index]
        return Riding(ride: ride, low: plan.name(index, .low, width: width), middle: plan.name(index, .middle, width: width),
                      full: plan.name(index, .full, width: width), scale: (plan.nameScale(width), 1), strip: hand, reach: plan.stripPitch, width: plan.width + 30)
    }

    /// In the list everyone is named, in the strip only who can be seen.
    private struct NameInStrip: ViewModifier {
        let plan: GroupPlan
        let index: Int
        let hand: GroupHand
        let ride: PanelRide

        func body(content: Content) -> some View {
            if ride.panel.nearest == .low {
                content.modifier(ShownInStrip(plan: plan, index: index, hand: hand))
            } else {
                content
            }
        }
    }
}

/// The dashed ring of someone whose place is not current, around a face that is smaller in its row than in the strip.
private struct RidingRing: View {
    let ride: PanelRide
    let color: Color

    var body: some View { Ring(top: ride.top, heights: ride.heights, color: color) }

    private struct Ring: View, Animatable {
        var top: CGFloat
        let heights: Panel.Heights
        let color: Color

        nonisolated var animatableData: CGFloat {
            get { top }
            set { top = newValue }
        }

        var body: some View {
            let size = PanelPhase(top: top, heights: heights).between(GroupPlan.stripFace, GroupPlan.face, GroupPlan.face)
            DashedRing(size: size, color: color, dashes: 32)
                .frame(width: size, height: size)
                .frame(width: GroupPlan.stripFace, height: GroupPlan.stripFace, alignment: .topLeading)
        }
    }
}

/// Keeps places free while people's names are on their way.
struct WaitingRows: View {
    let indices: Range<Int>
    let plan: GroupPlan
    let ride: PanelRide
    let hand: GroupHand

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(indices, id: \.self) { index in
                Circle().fill(Color.soft).frame(width: GroupPlan.stripFace, height: GroupPlan.stripFace)
                    .modifier(FaceLayer.face(index, plan, ride, hand))
                VStack(alignment: .leading, spacing: 9) {
                    Capsule().fill(Color.soft).frame(width: 92, height: 13)
                    Capsule().fill(Color.soft).frame(width: 156, height: 11)
                }
                .padding(.top, 5)
                .modifier(words(index))
                .modifier(Fading(ride: ride, fade: .list))
                Capsule().fill(Color.soft).frame(width: 44, height: 12)
                    .offset(x: plan.face(index, .low).x + (plan.isPair ? 70 : 6), y: plan.stripTop + (plan.isPair ? 22 : 68))
                    .modifier(Fading(ride: ride, fade: .strip))
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }

    private func words(_ index: Int) -> Riding {
        let middle = CGPoint(x: GroupPlan.textLeft, y: plan.words(index, .middle))
        return Riding(ride: ride, low: middle, middle: middle, full: CGPoint(x: middle.x, y: plan.words(index, .full)))
    }
}
