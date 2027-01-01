import CoreText
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: The sheet

/// What the phone leaves for a screen of getting in.
struct EntryStage: Equatable {
    let size: CGSize
    let top, bottom: CGFloat
    /// From the bottom of the screen to the top of the keyboard.
    var keyboard: CGFloat = 0

    var width: CGFloat { size.width }
    var isTyping: Bool { keyboard > 0 }
    /// What the sheet stands on.
    var foot: CGFloat { isTyping ? keyboard : bottom }
    /// The round button's top edge.
    var button: CGFloat { top < 30 ? top + 16 : top }
    /// The map reaches the lowest sheet there is, and is as large behind all of them, so that it never moves.
    var town: CGFloat { max(width / 402, (size.height - bottom - 220) / 620) }
    var isShort: Bool { size.height < 700 }
}

/// The white of the sheet, which goes on below whatever it stands on.
struct SheetEdge: Shape {
    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
            .path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 1000))
    }
}

/// One page of the sheet: words on top, and buttons that stay in view when the words get too long for the phone.
struct EntryPage<Words: View, Buttons: View>: View {
    let stage: EntryStage
    /// Between the two.
    let gap: CGFloat
    @ViewBuilder let words: Words
    @ViewBuilder let buttons: Buttons
    @State private var height: CGFloat = .infinity
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 0) {
            if type > .xxLarge || stage.isShort {
                ScrollView { words.frame(maxWidth: .infinity, alignment: .leading).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 } }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: height)
            } else {
                words.frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 12) { buttons }.padding(.horizontal, 16).padding(.top, gap)
        }
    }
}

// MARK: Words

struct EntryTitle: View {
    let text: String
    /// Not while a field takes the keyboard, which takes the screen reader along.
    var takesFocus = true
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        Text(text).inter(28, 700, line: 34, tracking: -0.56, wraps: true)
            .environment(\.largestText, 1.5)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($isFocused)
            .task {
                guard takesFocus else { return }
                try? await Task.sleep(for: .milliseconds(450))
                isFocused = true
            }
    }
}

/// Sentences at 17, with some of the words bold.
struct EntryWords: View {
    let text: String
    var bold: [String] = []
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    @Environment(\.largestText) private var largest

    init(_ text: String, bold: String...) {
        self.text = text
        self.bold = bold
    }

    var body: some View {
        // The end of a sentence is never one short word alone.
        var words = AttributedString(text.replacing("any time.", with: "any\u{A0}time."))
        for part in bold {
            guard let range = words.range(of: part) else { continue }
            words[range].font = Font(Inter.font(17 * min(largest, max(0.9, scale)), 600))
            words[range].foregroundColor = .ink
        }
        return Text(words).inter(17, 400, .second, line: 24, wraps: true).padding(.horizontal, 16)
    }
}

/// What went wrong, where it went wrong.
struct EntryError: View {
    let text: String

    var body: some View {
        Text(text).inter(15, 600, .destructive, line: 20, wraps: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: text.replacing("\n", with: " ")) }
    }
}

/// Words from one edge of the phone to the other, standing on a line. Their size comes from the width, never from a setting.
struct WideWord: Shape {
    private let ink: Path
    private let box: CGRect

    @MainActor init(_ text: String) {
        let size: CGFloat = 100, font = Inter.font(size, 700)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: -0.03 * size]))
        let all = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run), whole = CFRange(location: 0, length: count)
            var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, whole, &glyphs)
            CTRunGetPositions(run, whole, &places)
            for (glyph, place) in zip(glyphs, places) {
                guard let outline = CTFontCreatePathForGlyph(font as CTFont, glyph, nil) else { continue }
                // Letters are drawn upwards from the line, and the screen counts downwards.
                all.addPath(outline, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: place.x, ty: 0))
            }
        }
        ink = Path(all)
        box = all.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : all.boundingBoxOfPath
    }

    /// As wide as the rectangle, with its feet on the lower edge.
    func path(in rect: CGRect) -> Path {
        let scale = rect.width / box.width
        return ink.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: rect.minX - box.minX * scale, ty: rect.maxY))
    }
}

// MARK: Buttons and fields

/// 50 high and as wide as the sheet, in three looks.
struct EntryLabel: View {
    enum Look { case main, second, off
        /// Off for a moment, with words that can still be read.
        case wait
    }

    let title: String
    var look = Look.main
    var isWorking = false
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    @Environment(\.largestText) private var largest

    var body: some View {
        let ink: Color = look == .main ? .white : look == .off ? Color(hex: 0x8D90A0) : look == .wait ? .second : .ink
        Text(title).inter(17, 600, ink, line: 22, wraps: true).multilineTextAlignment(.center)
            .opacity(isWorking ? 0 : 1)
            .overlay { if isWorking { ProgressView().tint(ink) } }
            .padding(.horizontal, 12)
            .padding(.vertical, 14 + 5.5 * (min(largest, max(1, scale)) - 1))
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(look == .main ? Color.ink : .soft, in: .rect(cornerRadius: 16, style: .continuous))
            .animation(.easeOut(duration: 0.2), value: look)
    }
}

struct EntryButton: View {
    let title: String
    var look = EntryLabel.Look.main
    var isWorking = false
    let action: () -> Void

    var body: some View {
        Button { if !isWorking { action() } } label: { EntryLabel(title: title, look: look, isWorking: isWorking) }
            .buttonStyle(PressStyle())
            .disabled(look == .off)
            .accessibilityLabel(isWorking ? "\(title), working" : title)
    }
}

/// One line to type in.
struct EntryField<Extra: View>: View {
    let hint: String
    @Binding var text: String
    var isWrong = false
    /// A long text shows on several lines while nobody types in it.
    var wraps = false
    let isFocused: FocusState<Bool>.Binding
    @ViewBuilder let extra: Extra

    var body: some View {
        let isLong = wraps && !isFocused.wrappedValue && !text.isEmpty
        HStack(spacing: 10) {
            ZStack(alignment: .leading) {
                TextField("", text: $text, prompt: Text(hint).foregroundStyle(Color.second))
                    .inter(17, 400, line: 22)
                    .tint(.teal)
                    .focused(isFocused)
                    .opacity(isLong ? 0 : 1)
                    .frame(maxHeight: isLong ? 0 : nil)
                    .accessibilityLabel(hint)
                if isLong { Text(SettingsHome.breaking(text)).inter(17, 400, line: 22, wraps: true).accessibilityHidden(true) }
            }
            .padding(.vertical, 15.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            extra
        }
        .padding(.leading, 16)
        .padding(.trailing, Extra.self == EmptyView.self ? 16 : 10)
        .frame(minHeight: 56)
        .background(Color.soft, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isWrong ? Color.destructive : .teal, lineWidth: 2)
                .opacity(isWrong || isFocused.wrappedValue ? 1 : 0)
                .animation(.easeOut(duration: 0.12), value: isWrong)
                .animation(.easeOut(duration: 0.12), value: isFocused.wrappedValue)
        }
        .contentShape(.rect)
        .onTapGesture { isFocused.wrappedValue = true }
    }
}

extension EntryField where Extra == EmptyView {
    init(hint: String, text: Binding<String>, isWrong: Bool = false, wraps: Bool = false, isFocused: FocusState<Bool>.Binding) {
        self.init(hint: hint, text: text, isWrong: isWrong, wraps: wraps, isFocused: isFocused) { EmptyView() }
    }
}

/// iOS's own Paste, because any other button makes iOS ask for permission first. It is dimmed by itself when nothing readable was copied.
struct PasteKey: View {
    let take: @MainActor (String) -> Void

    var body: some View { Key(take: take).frame(width: 68, height: 44) }

    private struct Key: UIViewRepresentable {
        let take: @MainActor (String) -> Void

        func makeUIView(context: Context) -> Holder { Holder() }
        func updateUIView(_ view: Holder, context: Context) { view.take = take }
    }

    /// Only a view can be what iOS pastes into.
    final class Holder: UIView {
        var take: @MainActor (String) -> Void = { _ in }
        private let key: UIPasteControl

        init() {
            let looks = UIPasteControl.Configuration()
            looks.displayMode = .labelOnly
            looks.baseBackgroundColor = UIColor(Color.ink)
            looks.baseForegroundColor = .white
            looks.cornerStyle = .fixed
            looks.cornerRadius = 10
            key = UIPasteControl(configuration: looks)
            super.init(frame: .zero)
            pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.url.identifier, UTType.plainText.identifier])
            key.target = self
            // Its words would outgrow the room in the field, and then iOS leaves them out.
            key.maximumContentSizeCategory = .large
            addSubview(key)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            key.frame = CGRect(x: 0, y: (bounds.height - 36) / 2, width: bounds.width, height: 36)
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            // 44 high for the finger.
            bounds.contains(point) ? key.hitTest(convert(CGPoint(x: point.x, y: bounds.midY), to: key), with: event) : nil
        }

        override func paste(itemProviders: [NSItemProvider]) {
            guard let item = itemProviders.first else { return }
            let put: @Sendable (String?) -> Void = { found in
                Task { @MainActor [weak self] in self?.take(found ?? "") }
            }
            // A copied link can be a web address, text or both.
            if item.canLoadObject(ofClass: URL.self) {
                _ = item.loadObject(ofClass: URL.self) { link, _ in put(link?.absoluteString) }
            } else {
                _ = item.loadObject(ofClass: String.self) { found, _ in put(found) }
            }
        }
    }
}

/// The keyboard behind the eight places of a code. What it types goes where the caret is.
struct CodeKeys: UIViewRepresentable {
    /// Lights up the keyboard's own Join.
    let canSend: Bool
    let type: (String) -> Void
    let delete: () -> Void
    let send: () -> Void

    func makeUIView(context: Context) -> Keys { Keys() }

    func updateUIView(_ view: Keys, context: Context) {
        (view.type, view.delete, view.send) = (type, delete, send)
        // The keyboard only looks at whether there is any text.
        let text = canSend ? " " : ""
        if view.text != text { view.text = text }
    }

    /// Never shows or keeps what is typed. Only a real field gets a keyboard with capitals.
    final class Keys: UITextField, UITextFieldDelegate {
        var type: (String) -> Void = { _ in }, delete: () -> Void = {}, send: () -> Void = {}

        init() {
            super.init(frame: .zero)
            alpha = 0.02
            tintColor = .clear
            delegate = self
            keyboardType = .asciiCapable
            autocapitalizationType = .allCharacters
            autocorrectionType = .no
            spellCheckingType = .no
            smartDashesType = .no
            returnKeyType = .join
            enablesReturnKeyAutomatically = true
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }

        override func deleteBackward() { delete() }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString text: String) -> Bool {
            if !text.isEmpty { type(text) }
            return false
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            send()
            return false
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { becomeFirstResponder() }
        }
    }
}

// MARK: You

/// Your face as it stands on the sheet, with a ring that closes once you share.
struct EntryFace: View {
    let likeness: Likeness
    /// Nobody can see you yet.
    let isOpen: Bool
    /// How much of the ring is closed.
    let closed: CGFloat
    var size: CGFloat = 84

    var body: some View {
        let ink = likeness.color.ink, scale = size / 84
        ZStack {
            Circle().fill(.white)
            Circle().inset(by: 1.5).stroke(ink, style: StrokeStyle(lineWidth: 2.5, dash: [7.5, 5.22])).opacity(isOpen ? 1 : 0)
            Circle().inset(by: 1.5 * scale).trim(from: 0, to: isOpen ? closed : 1).stroke(ink, lineWidth: 3 * scale).rotationEffect(.degrees(-90))
                .opacity(isOpen && closed == 0 ? 0 : 1)
            Face(likeness: likeness, size: 72 * scale)
        }
        .frame(width: size, height: size)
        .shade(0x17172F, 0.2, y: 2, blur: 5)
        .accessibilityHidden(true)
    }
}

/// Room for someone who could be there.
struct OpenPlace: View {
    var body: some View {
        ZStack {
            Circle().inset(by: 2.5).stroke(.white, lineWidth: 5)
            Circle().inset(by: 1.5).stroke(Color.second, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7.5, 5.22]))
        }
        .frame(width: 84, height: 84)
        .accessibilityHidden(true)
    }
}

/// Lines and grounds as the drawing gives them, 402 wide, stretched only across.
struct Sketch: Shape {
    let outline: String
    /// Starts this far down.
    var top: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        Path(outline: outline).applying(CGAffineTransform(a: rect.width / 402, b: 0, c: 0, d: 1, tx: rect.minX, ty: rect.minY + top))
    }
}

extension Sketch {
    /// One line of a day. Without dashes it is a full one.
    func pen(_ color: Color, _ width: CGFloat = 2.5, _ dash: [CGFloat] = []) -> some View {
        stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
    }
}
