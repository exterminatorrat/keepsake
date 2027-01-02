import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// Goes to a page from anywhere, on whichever stack is showing.
    @Entry var openRoute: @MainActor (Route) -> Void = { _ in }
    /// Back to the map, with this group on it, or the first one that is left.
    @Entry var showGroup: @MainActor (SharingGroup.ID?) -> Void = { _ in }
    /// Sharing needs a recording. This starts one, with the questions iOS asks for it.
    @Entry var startRecording: @MainActor () -> Void = {}
}

/// The boards draw the top of a page in three ways.
enum PageHeader {
    case form, manage, account

    var height: CGFloat { self == .manage ? 96 : 80 }
    var button: CGPoint { self == .form ? CGPoint(x: 20, y: 23) : CGPoint(x: 18, y: self == .manage ? 28 : 24) }
    var icon: String { self == .form ? "back.day" : self == .manage ? "back.manage" : "back.settings" }

    @MainActor @ViewBuilder func name(_ title: String) -> some View {
        switch self {
        case .form, .manage, .account:
            Text(title).type(.section).multilineTextAlignment(.center).padding(.horizontal, 66).padding(.top, Design.Space.section)
        }
    }
}

/// A page under a round back button and its name.
struct TitledPage<Content: View, Footer: View>: View {
    var title = ""
    var fill = Design.Palette.canvas
    var header = PageHeader.form
    /// The space the board leaves under what stands at the end of the page.
    var end: CGFloat = 27
    var back: (() -> Void)?
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GeometryReader { proxy in
            let stage = MapHome.stage(proxy)
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    header.name(title).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                    RoundButton(icon: header.icon, label: "Back", iconSize: header == .form ? 20 : 22) { if let back { back() } else { dismiss() } }
                        .offset(x: header.button.x, y: header.button.y)
                }
                .frame(minHeight: header.height, alignment: .top)
                ScrollView {
                    content.frame(maxWidth: .infinity, alignment: .top).padding(.bottom, 20)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                footer.padding(.bottom, max(end, stage.bottom - 7))
            }
            .padding(.top, stage.top)
            .ignoresSafeArea()
        }
        .page(fill)
    }
}

/// The one big action at the end of a page.
struct WideButton: View {
    enum Look { case main, soft, plain }

    let title: String
    var icon: String?
    var look = Look.main
    var height: CGFloat = Design.Size.button
    var isWorking = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title) }
            .buttonStyle(WidePressStyle(title: title, icon: icon, look: look, height: height, isWorking: isWorking, isEnabled: isEnabled))
            .disabled(isWorking || !isEnabled)
    }
}

/// The same button's face, for the places that need a share sheet or a link behind it.
struct WideLabel: View {
    let title: String
    var icon: String?
    var look = WideButton.Look.main
    var height: CGFloat = Design.Size.button
    var isWorking = false
    var isEnabled = true
    var pressed = false

    var body: some View {
        let color: Color = !isEnabled ? .quiet : look == .main ? Design.Palette.onAction : .ink
        let fill = !isEnabled ? Design.Palette.disabled : look == .main
            ? (pressed ? Design.Palette.pressed : Design.Palette.action)
            : (pressed || look == .soft ? Design.Palette.tint : .surface)
        HStack(spacing: Design.Space.xs) {
            if let icon { Icon(icon, 19, color) }
            Text(title).type(.button, color).multilineTextAlignment(.center)
        }
        .opacity(isWorking ? 0 : 1)
        .overlay { if isWorking { ProgressView().tint(color).accessibilityLabel("Working") } }
        .padding(.horizontal, Design.Space.lg)
        .padding(.vertical, Design.Space.xs)
        .frame(maxWidth: .infinity)
        .frame(minHeight: max(Design.Size.button, height))
        .background { Capsule().fill(fill).raised(.float, enabled: isEnabled && look == .plain && !pressed) }
        .contentShape(.capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isWorking ? "Working" : "")
        .accessibilityAddTraits(.isButton)
    }
}

private struct WidePressStyle: ButtonStyle {
    let title: String
    let icon: String?
    let look: WideButton.Look
    let height: CGFloat
    let isWorking: Bool
    let isEnabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        WideLabel(title: title, icon: icon, look: look, height: height, isWorking: isWorking,
                  isEnabled: isEnabled, pressed: configuration.isPressed)
            .animation(reduceMotion ? nil : Design.Motion.press, value: configuration.isPressed)
    }
}

/// A line under a field or a button when something didn't work.
struct ProblemText: View {
    let text: String?

    var body: some View {
        if let text {
            HStack(alignment: .top, spacing: Design.Space.xs) {
                Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                Text(text).type(.caption, Design.Palette.destructive)
            }
            .foregroundStyle(Design.Palette.destructive)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One field on its own, the way the join page draws it.
struct BigField: View {
    let prompt: String
    @Binding var text: String
    var isWrong = false
    var clears = true
    var pastes = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.xxs) {
            Text(prompt).type(.caption).accessibilityHidden(true)
            HStack(spacing: Design.Space.xs) {
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Color.quiet))
                .type(.body, wraps: false)
                .focused($focused)
                .accessibilityLabel(prompt)
            if clears, !text.isEmpty {
                Button { text = "" } label: {
                    Icon("close", 12, .quiet).frame(width: 22, height: 22)
                        .background(Design.Palette.tint, in: .circle)
                        .frame(width: Design.Size.tap, height: Design.Size.tap)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Clear")
            } else if pastes {
                // iOS's own button, because any other one makes iOS ask for permission first.
                // A copied link can be a web address, text or both.
                PasteButton(supportedContentTypes: [.url, .plainText]) { @Sendable [text = $text] copied in
                    guard let item = copied.first else { return }
                    @Sendable func put(_ found: String?) {
                        guard let found else { return }
                        Task { @MainActor in text.wrappedValue = found }
                    }
                    if item.canLoadObject(ofClass: URL.self) {
                        _ = item.loadObject(ofClass: URL.self) { link, _ in put(link?.absoluteString) }
                    } else {
                        _ = item.loadObject(ofClass: String.self) { found, _ in put(found) }
                    }
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
                .tint(.teal)
            }
            }
            .padding(.horizontal, Design.Space.md)
            .frame(minHeight: Design.Size.field)
            .card(Design.Radius.field, border: isWrong ? Design.Palette.destructive : nil)
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: Design.Radius.field + 2)
                        .strokeBorder(Design.Palette.focus, lineWidth: 2).padding(-4)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

/// A question that has to be answered before something can't be taken back.
struct Question: Identifiable {
    let icon: String
    var isRed = false
    let title: String
    let text: String
    let yes: String
    let act: @MainActor () async throws -> Void

    var id: String { title }
}

struct QuestionDialog: View {
    let question: Question
    let close: () -> Void
    @State private var isWorking = false
    @State private var problem: String?
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        ZStack {
            Design.Palette.modalScrim.ignoresSafeArea().onTapGesture { if !isWorking { close() } }.accessibilityHidden(true)
            ScrollView {
              VStack(spacing: Design.Space.sm) {
                Icon(question.icon, 23, question.isRed ? Design.Palette.destructive : .ink)
                    .frame(width: 47, height: 47).background(Design.Palette.tint, in: .circle)
                Text(question.title).type(.title).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader).accessibilityFocused($titleFocused)
                Text(problem ?? question.text).type(.body, problem == nil ? .quiet : Design.Palette.destructive)
                    .multilineTextAlignment(.center)
                VStack(spacing: Design.Space.xs) {
                    let fill = question.isRed ? Design.Palette.destructive : Design.Palette.action
                    button(question.yes, Design.Palette.onAction, fill) {
                        isWorking = true
                        Task {
                            do {
                                try await question.act()
                                close()
                            } catch { problem = GroupProblem(any: error).message }
                            isWorking = false
                        }
                    }
                    button("Cancel", .ink, Design.Palette.tint, action: close)
                }
                .padding(.top, 5)
                .disabled(isWorking)
                .opacity(isWorking ? 0.6 : 1)
              }
              .padding(Design.Space.lg)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: 330)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color.surface, in: .rect(cornerRadius: Design.Radius.alert))
            .padding(Design.Space.md)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { if !isWorking { close() } }
            .onAppear { titleFocused = true }
        }
        // In the middle of the screen, not of what the bars leave free.
        .ignoresSafeArea()
    }

    private func button(_ title: String, _ color: Color, _ fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).type(.button, color).multilineTextAlignment(.center)
                .padding(Design.Space.xs).frame(maxWidth: .infinity, minHeight: Design.Size.button)
                .background(fill, in: .capsule)
        }
        .buttonStyle(PressStyle())
    }
}

extension View {
    func asks(_ question: Binding<Question?>) -> some View {
        accessibilityHidden(question.wrappedValue != nil)
            .overlay { if let asked = question.wrappedValue { QuestionDialog(question: asked) { question.wrappedValue = nil } } }
    }
}

extension GroupProblem {
    /// What to say about anything that was thrown.
    init(any error: any Error) { self = error as? GroupProblem ?? .failed }
}

/// A drawn landscape until groups can have a picture of their own.
struct Cover: View {
    let look: Int
    let size: CGFloat

    nonisolated static let count = 4
    private static let looks: [(sky: UInt32, low: UInt32, sun: UInt32, far: UInt32, near: UInt32)] = [
        (0x9FC3D6, 0xE9F0EE, 0xFFF6DC, 0x6F93A3, 0x2F5D5B), (0xB9D7C6, 0xEFF5E8, 0xFFF3CF, 0x6FA287, 0x2E6048),
        (0xE8C6A8, 0xF9EBDD, 0xFFF8E8, 0xB5806A, 0x6B4A52), (0xA9B8DC, 0xEDE7F1, 0xFFF1E0, 0x7580AE, 0x39426E),
    ]

    var body: some View {
        let look = Self.looks[look % Self.count]
        Canvas { context, canvas in
            let s = canvas.width
            func hill(_ points: [(CGFloat, CGFloat)]) -> Path {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: s))
                    for (x, y) in points { path.addLine(to: CGPoint(x: x * s, y: y * s)) }
                    path.addLine(to: CGPoint(x: s, y: s))
                    path.closeSubpath()
                }
            }
            context.fill(Path(CGRect(x: 0, y: 0, width: s, height: s)), with: .linearGradient(
                Gradient(colors: [Color(hex: look.sky), Color(hex: look.low)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s * 0.75)))
            context.fill(Path(ellipseIn: CGRect(x: s * 0.62, y: s * 0.2, width: s * 0.15, height: s * 0.15)), with: .color(Color(hex: look.sun)))
            context.fill(hill([(0, 0.66), (0.18, 0.5), (0.3, 0.58), (0.52, 0.36), (0.7, 0.55), (0.82, 0.48), (1, 0.64)]), with: .color(Color(hex: look.far)))
            context.fill(hill([(0, 0.78), (0.25, 0.68), (0.5, 0.8), (0.78, 0.66), (1, 0.76)]), with: .color(Color(hex: look.near)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension SharingGroup {
    /// The same one for everybody, because it comes from the group's own id.
    var cover: Int { Int(id.uuid.15) % Cover.count }
}
