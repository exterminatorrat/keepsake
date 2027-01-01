import SwiftUI

/// What stands at the end of a row, in its own color when it needs a look.
struct SettingsValue: Equatable {
    let text: String
    var color: Color = .second

    init(_ text: String, _ color: Color = .second) {
        self.text = text
        self.color = color
    }
}

/// A page on the sheet: white, no cards, its name between the way back and the edge.
struct SettingsPageView<Content: View, Footer: View>: View {
    var title = ""
    var subtitle: String?
    /// Takes the title's place once the content with the same words has gone under it.
    var scrolledTitle: String?
    /// How far that is.
    var titleAt: CGFloat = 110
    /// Only the first page has a cross.
    var close: (() -> Void)?
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.settingsTop) private var top
    @State private var hasLeft = false
    @State private var isScrolled = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 50)
            }
            .scrollBounceBehavior(.always)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                let left = y > titleAt, scrolled = y > 1
                if left != hasLeft { withAnimation(.easeOut(duration: 0.15)) { hasLeft = left } }
                if scrolled != isScrolled { withAnimation(.easeOut(duration: 0.15)) { isScrolled = scrolled } }
            }
            footer
        }
        .padding(.top, top)
        .ignoresSafeArea()
        .page(.white)
    }

    private var header: some View {
        ZStack(alignment: .top) {
            ZStack {
                let words = hasLeft ? scrolledTitle ?? title : title
                VStack(spacing: 0) {
                    Text(words).inter(17, 600, line: 22, tracking: -0.19).accessibilityAddTraits(.isHeader)
                    if let subtitle { Text(subtitle).inter(13, 400, .second, line: 18, tracking: -0.14) }
                }
                .id(words)
                .transition(.opacity)
            }
            .padding(.horizontal, 64)
            .frame(maxWidth: .infinity)
            .padding(.top, subtitle == nil ? 21 : 13)
            HStack {
                if let close {
                    Spacer()
                    CornerButton(icon: "round.close", label: "Close settings", action: close)
                } else {
                    CornerButton(icon: "round.back", label: "Back") { dismiss() }
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
        }
        .frame(height: 60, alignment: .top)
        .overlay(alignment: .bottom) { Color.hairline.frame(height: 1).opacity(isScrolled ? 1 : 0) }
        .background(.white)
        .zIndex(1)
    }
}

extension SettingsPageView where Footer == EmptyView {
    init(title: String = "", subtitle: String? = nil, scrolledTitle: String? = nil, titleAt: CGFloat = 110, close: (() -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, scrolledTitle: scrolledTitle, titleAt: titleAt, close: close, content: content) { EmptyView() }
    }
}

/// A heading with its rows.
struct SettingsSection<Rows: View>: View {
    let title: String
    var top: CGFloat = 28
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).inter(22, 700, line: 28, tracking: -0.4, wraps: true).lineLimit(3)
                .padding(.horizontal, 16).padding(.top, top).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            rows
        }
    }
}

/// One row, which is one button from edge to edge.
struct SettingsRow<Picture: View, Extra: View>: View {
    let title: String
    var detail: String?
    var value: SettingsValue?
    /// Where the words start.
    var inset: CGFloat = 60
    var height: CGFloat = 60
    var hasLine = true
    var hasChevron = true
    /// Nil for something that can only be read.
    var action: (() -> Void)?
    @ViewBuilder let picture: Picture
    /// Just before the value.
    @ViewBuilder let extra: Extra
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if let action {
            Button(action: action) { words }
                .buttonStyle(RowPress(inset: inset, hasLine: hasLine))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(.isButton)
        } else {
            words.overlay(alignment: .bottom) { if hasLine { Color.hairline.frame(height: 1).padding(.leading, inset).padding(.trailing, 16) } }
                .accessibilityElement(children: .combine)
        }
    }

    private var spoken: String { [title, detail, value?.text].compactMap { $0 }.joined(separator: ", ") }

    private var words: some View {
        let isLarge = type > .xxLarge
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).inter(17, 600, line: 22, tracking: -0.19, wraps: true).lineLimit(3).multilineTextAlignment(.leading)
                if let detail { Text(detail).inter(15, 400, .second, line: 20, tracking: -0.17, wraps: isLarge).multilineTextAlignment(.leading) }
                if isLarge, let value { end(value).multilineTextAlignment(.leading) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isLarge {
                extra
                if let value { end(value).layoutPriority(1).contentTransition(.opacity) }
            }
            if hasChevron { Icon("set.chevron", 16, Color(hex: 0x8D90A0)) }
        }
        .padding(.vertical, 9)
        .padding(.leading, inset)
        .padding(.trailing, 16)
        .frame(minHeight: height)
        .overlay(alignment: .leading) { picture.padding(.leading, 16) }
    }

    private func end(_ value: SettingsValue) -> some View {
        Text(value.text).inter(17, value.color == .second ? 400 : 600, value.color, line: 22, tracking: -0.19, wraps: type > .xxLarge)
    }
}

extension SettingsRow where Extra == EmptyView {
    init(title: String, detail: String? = nil, value: SettingsValue? = nil, inset: CGFloat = 60, height: CGFloat = 60, hasLine: Bool = true,
         hasChevron: Bool = true, action: (() -> Void)?, @ViewBuilder picture: () -> Picture) {
        self.init(title: title, detail: detail, value: value, inset: inset, height: height, hasLine: hasLine, hasChevron: hasChevron, action: action,
                  picture: picture) { EmptyView() }
    }
}

extension SettingsRow where Extra == EmptyView, Picture == Icon {
    init(_ icon: String, _ title: String, value: SettingsValue? = nil, hasLine: Bool = true, action: @escaping () -> Void) {
        self.init(title: title, value: value, hasLine: hasLine, action: action) { Icon(icon, 24) }
    }
}

extension SettingsRow where Extra == EmptyView, Picture == EmptyView {
    /// Without a picture the words start at the edge.
    init(plain title: String, detail: String? = nil, value: SettingsValue? = nil, height: CGFloat = 60, hasLine: Bool = true, hasChevron: Bool = true,
         action: (() -> Void)?) {
        self.init(title: title, detail: detail, value: value, inset: 16, height: height, hasLine: hasLine, hasChevron: hasChevron, action: action) { EmptyView() }
    }
}

/// A line that explains something, in the margins every page shares.
struct SettingsNote: View {
    let text: String
    var color = Color.second

    var body: some View {
        Text(text).inter(15, 400, color, line: 20, tracking: -0.17, wraps: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
    }
}

struct SettingsLine: View {
    var body: some View { Color.hairline.frame(height: 1).padding(.horizontal, 16) }
}

/// Faces in one row in the middle of a page, however many there are.
struct WideFaces: View {
    let people: [Person]
    let count: Int

    var body: some View {
        let shown = count > 5 ? Array(people.prefix(4)) : people
        HStack(spacing: 10) {
            ForEach(shown) { Face(likeness: $0.likeness, size: 48) }
            if count > shown.count { MoreFaces(count: count - shown.count, size: 48) }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Main buttons in settings, 50 high, with the words as large as the rows'.
struct SettingsButton: View {
    enum Look { case main, soft, red }

    let title: String
    var look = Look.soft
    var isWorking = false
    let action: () -> Void

    var body: some View {
        let (fill, ink): (Color, Color) = switch look {
        case .main: (.ink, .white)
        case .soft: (.soft, .ink)
        case .red: (Color(hex: 0xFBEBEC), .destructive)
        }
        Button(action: action) {
            Text(title).inter(17, 600, ink, line: 22, tracking: -0.19).minimumScaleFactor(0.8)
                .opacity(isWorking ? 0 : 1)
                .overlay { if isWorking { ProgressView().tint(ink) } }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(fill, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .disabled(isWorking)
    }
}

/// The switch as the boards draw it. iOS 26 makes its own a good deal wider.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label.frame(maxWidth: .infinity, alignment: .leading)
            Capsule().fill(configuration.isOn ? Color.teal : Color(hex: 0xC7C9D6))
                .frame(width: 51, height: 31)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .ink.opacity(0.16), radius: 3, y: 1.5).padding(2)
                }
                .animation(.spring(duration: 0.25, bounce: 0), value: configuration.isOn)
        }
        .contentShape(.rect)
        .onTapGesture { configuration.isOn.toggle() }
        .gesture(DragGesture(minimumDistance: 12).onEnded { drag in
            let move = drag.translation
            if abs(move.width) > abs(move.height), (move.width > 0) != configuration.isOn { configuration.isOn.toggle() }
        })
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A question that has to be answered before something can't be taken back.
struct Question: Identifiable {
    let title: String
    let text: String
    /// What happens when you leave everything as it is.
    let no: String
    let yes: String
    let act: @MainActor () async throws -> Void

    var id: String { title }
}

/// The question, in a card at the bottom where the thumb is.
struct QuestionCard: View {
    let question: Question
    @Binding var isWorking: Bool
    let close: () -> Void
    @State private var problem: String?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(question.title).inter(22, 700, line: 28, tracking: -0.4, wraps: true).accessibilityAddTraits(.isHeader)
            let text = problem ?? question.text
            if !text.isEmpty { Text(text).inter(17, 400, problem == nil ? .second : .destructive, line: 24, tracking: -0.19, wraps: true).padding(.top, 8) }
            let isLarge = type > .xxLarge
            let layout = isLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if isLarge { yes; no } else { no; yes }
            }
            .padding(.top, 24)
        }
        .padding(.top, 28)
        .padding(.horizontal, 24)
        .padding(.bottom, 34)
        .background(.white, in: .rect(cornerRadius: 40, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var no: some View { SettingsButton(title: question.no) { if !isWorking { close() } } }

    private var yes: some View {
        SettingsButton(title: question.yes, look: .red, isWorking: isWorking) {
            isWorking = true
            problem = nil
            Task {
                do {
                    try await question.act()
                    close()
                } catch {
                    problem = GroupProblem(any: error).message
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
                isWorking = false
            }
        }
    }

    /// Over everything, for as long as there is something to ask.
    struct Place: View {
        @Binding var question: Question?
        @State private var isWorking = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            ZStack(alignment: .bottom) {
                if let asked = question {
                    Color.ink.opacity(0.38).contentShape(.rect).onTapGesture { if !isWorking { question = nil } }.zIndex(1).transition(.opacity).accessibilityHidden(true)
                    QuestionCard(question: asked, isWorking: $isWorking) { question = nil }
                        .padding(8)
                        .zIndex(2)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .ignoresSafeArea()
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: question == nil ? 0.3 : 0.38, bounce: 0), value: question?.id)
            .sensoryFeedback(.warning, trigger: question?.id) { _, id in id != nil }
        }
    }
}
