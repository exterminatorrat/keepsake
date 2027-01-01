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
        case .form: Text(title).inter(19, 650, line: 27).padding(.top, 33)
        case .manage: Text(title).inter(19, 700, line: 25, tracking: -0.475).padding(.top, 39.5)
        case .account: Text(title).inter(21, 650, line: 29, tracking: -0.4).padding(.top, 34)
        }
    }
}

/// A page under a round back button and its name.
struct TitledPage<Content: View, Footer: View>: View {
    var title = ""
    var fill = Color(hex: 0xF8F9FB)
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
                    RoundButton(icon: header.icon, label: "Back", iconSize: header == .form ? 20 : 22, fill: .white) { if let back { back() } else { dismiss() } }
                        .offset(x: header.button.x, y: header.button.y)
                }
                .frame(height: header.height, alignment: .top)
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
    var height: CGFloat = 53
    var isWorking = false
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) { WideLabel(title: title, icon: icon, look: look, height: height, isWorking: isWorking, isEnabled: isEnabled) }
            .buttonStyle(PressStyle())
            .disabled(isWorking || !isEnabled)
    }
}

/// The same button's face, for the places that need a share sheet or a link behind it.
struct WideLabel: View {
    let title: String
    var icon: String?
    var look = WideButton.Look.main
    var height: CGFloat = 53
    var isWorking = false
    var isEnabled = true

    var body: some View {
        let color: Color = !isEnabled ? Color(hex: 0x586779) : look == .main ? .white : look == .soft ? Color(hex: 0x145E56) : .ink
        let fill = !isEnabled ? Color(hex: 0xDBE4E4) : look == .main ? Color.teal : look == .soft ? Color(hex: 0xE8F0EE) : Color(hex: 0xEFF2F5)
        HStack(spacing: 10) {
            if isWorking { ProgressView().tint(color) } else {
                if let icon { Icon(icon, 19, color) }
                Text(title).inter(height < 50 ? 14 : 15, height == 53 ? 640 : 700, color, line: 20)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(fill, in: .rect(cornerRadius: height == 53 ? 17 : 15, style: .circular))
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }
}

/// A line under a field or a button when something didn't work.
struct ProblemText: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text).inter(13, 650, Color(hex: 0xA23F49), line: 18, wraps: true)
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

    var body: some View {
        HStack(spacing: 10) {
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Color(hex: 0x82929D)))
                .inter(18, 650, line: 25)
                .accessibilityLabel(prompt)
            if clears, !text.isEmpty {
                Button { text = "" } label: {
                    Icon("close", 12, Color(hex: 0x586779)).frame(width: 22, height: 22).background(Color(hex: 0xE0E5EA), in: .circle)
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
        .padding(.leading, 17)
        .padding(.trailing, pastes && text.isEmpty ? 11 : 17)
        .frame(height: 60)
        .card(15, fill: Color(hex: isWrong ? 0xFAEEF0 : 0xEFF2F5), border: Color(hex: isWrong ? 0xA23F49 : 0xCDD8DA), width: 1.5)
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

    var body: some View {
        ZStack {
            Color(hex: 0x17172F, 0.38).ignoresSafeArea().onTapGesture { if !isWorking { close() } }
            VStack(spacing: 12) {
                Icon(question.icon, 23, question.isRed ? Color(hex: 0xBA2637) : .ink).frame(width: 47, height: 47)
                    .background(question.isRed ? Color(hex: 0xFDECEE) : .mint, in: .circle)
                Text(question.title).inter(20, 720, line: 26, tracking: -0.36, wraps: true).multilineTextAlignment(.center)
                Text(problem ?? question.text).inter(14, 460, Color(hex: problem == nil ? 0x656C80 : 0xA23F49), line: 18, wraps: true)
                    .multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    button(question.yes, .white, question.isRed ? Color(hex: 0xBA2637) : .ink) {
                        isWorking = true
                        Task {
                            do {
                                try await question.act()
                                close()
                            } catch { problem = GroupProblem(any: error).message }
                            isWorking = false
                        }
                    }
                    button("Cancel", .ink, Color(hex: 0xEDF0F4), action: close)
                }
                .padding(.top, 5)
                .disabled(isWorking)
                .opacity(isWorking ? 0.6 : 1)
            }
            .padding(EdgeInsets(top: 24, leading: 20, bottom: 18, trailing: 20))
            .frame(width: 330)
            .background(.white, in: .rect(cornerRadius: 23, style: .circular))
            .dialogCard()
            .accessibilityAddTraits(.isModal)
        }
        // In the middle of the screen, not of what the bars leave free.
        .ignoresSafeArea()
    }

    private func button(_ title: String, _ color: Color, _ fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).inter(15, 650, color, line: 20).frame(maxWidth: .infinity).frame(height: 48)
                .background(fill, in: .rect(cornerRadius: 14, style: .circular))
        }
        .buttonStyle(PressStyle())
    }
}

extension View {
    func asks(_ question: Binding<Question?>) -> some View {
        dialog(question.wrappedValue) { QuestionDialog(question: $0) { question.wrappedValue = nil } }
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
