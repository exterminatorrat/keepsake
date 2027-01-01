import CoreText
import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32, _ opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }

    static let ink = Color(hex: 0x17172F)
    static let teal = Color(hex: 0x08776E)
    static let mint = Color(hex: 0xE2F3EF)
    static let surface = Color(hex: 0xFCFCFE)
    static let quiet = Color(hex: 0x6D7081)
    static let grabber = Color(hex: 0xC9CBD4)
    /// Words that come second, on white.
    static let second = Color(hex: 0x5B5E70)
    static let hairline = Color(hex: 0xE6E7EC)
    /// Under buttons that aren't the main one.
    static let soft = Color(hex: 0xEFF0F4)
    /// What floats over satellite pictures.
    static let night = Color(hex: 0x23252F)
    static let warning = Color(hex: 0x9A5609)
    static let destructive = Color(hex: 0xB42332)
}

/// Inter with the optical size and exact weight the design uses. The system can't pick either from a name.
@MainActor
enum Inter {
    private struct Key: Hashable { let size, weight: Int }
    private static var fonts: [Key: UIFont] = [:]
    private static let descriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "Inter", withExtension: "ttf") else { return nil }
        return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    }()

    static func font(_ size: CGFloat, _ weight: CGFloat) -> UIFont {
        // Tenths of a point, so a font that grows with a finger doesn't fill the cache.
        let key = Key(size: Int((size * 10).rounded()), weight: Int(weight))
        if let font = fonts[key] { return font }
        let size = CGFloat(key.size) / 10
        let font: UIFont
        if let descriptor {
            let axes = [0x6F70_737A: min(32, max(14, size)), 0x7767_6874: weight] as [NSNumber: CGFloat]
            let varied = CTFontDescriptorCreateCopyWithAttributes(
                descriptor, [kCTFontVariationAttribute: axes] as CFDictionary
            )
            font = CTFontCreateWithFontDescriptor(varied, size, nil) as UIFont
        } else {
            font = .systemFont(ofSize: size, weight: weight > 625 ? .semibold : .medium)
        }
        fonts[key] = font
        return font
    }
}

private struct InterText: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var scale = 1.0
    let size: CGFloat
    let weight: CGFloat
    let color: Color
    let line: CGFloat
    let tracking: CGFloat
    let wraps: Bool

    func body(content: Content) -> some View {
        // The sheets have fixed stops, so text grows with the reader's setting only as far as they can hold it.
        let scale = min(1.3, max(0.9, scale))
        let font = Inter.font(size * scale, weight)
        let styled = content.font(Font(font)).tracking(tracking * scale).foregroundStyle(color)
        if wraps {
            styled
                .lineSpacing(max(0, line * scale - font.lineHeight))
                .padding(.vertical, (line * scale - font.lineHeight) / 2)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            styled.lineLimit(1).frame(height: line * scale)
        }
    }
}

extension View {
    /// Text as the design file gives it: size, weight, color, line height and tracking in points.
    func inter(_ size: CGFloat, _ weight: CGFloat, _ color: Color = .ink, line: CGFloat? = nil,
               tracking: CGFloat = 0, wraps: Bool = false) -> some View {
        modifier(InterText(size: size, weight: weight, color: color, line: line ?? (size * 1.13), tracking: tracking, wraps: wraps))
    }

    /// A design file blurs twice as far as SwiftUI's radius.
    func shade(_ hex: UInt32, _ opacity: Double, y: CGFloat, blur: CGFloat) -> some View {
        // As one shape, or every picture and word inside would cast its own shadow.
        compositingGroup().shadow(color: Color(hex: hex, opacity), radius: blur / 2, y: y)
    }

    func card(_ radius: CGFloat, fill: Color = .white, border: Color, width: CGFloat = 1) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .circular).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(border, lineWidth: width))
    }
}

struct Icon: View {
    let name: String
    let size: CGFloat
    let color: Color

    init(_ name: String, _ size: CGFloat, _ color: Color = .ink) {
        self.name = name
        self.size = size
        self.color = color
    }

    var body: some View {
        Image(name).resizable().renderingMode(.template).foregroundStyle(color)
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// What is pressed gives way under the finger and dims a little.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Press(label: configuration.label, isPressed: configuration.isPressed) }

    private struct Press<Label: View>: View {
        let label: Label
        let isPressed: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            label.contentShape(.rect)
                .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(isPressed ? 0.82 : 1)
                .animation(.easeOut(duration: 0.12), value: isPressed)
        }
    }
}

/// A dialog's card grows the last bit into place while the whole dialog fades in.
private struct DialogCard: ViewModifier {
    @State private var isThere = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.scaleEffect(isThere || reduceMotion ? 1 : 0.95)
            .onAppear { withAnimation(.spring(duration: 0.28, bounce: 0.1)) { isThere = true } }
    }
}

extension View {
    func dialogCard() -> some View { modifier(DialogCard()) }

    /// A dialog over everything, for as long as there is something to ask or say.
    func dialog<Item, Dialog: View>(_ item: Item?, @ViewBuilder dialog: @escaping (Item) -> Dialog) -> some View {
        overlay {
            ZStack { if let item { dialog(item).transition(.opacity) } }.animation(.easeOut(duration: 0.18), value: item != nil)
        }
    }
}

enum Words {
    /// The empty day's title. Only today is called today.
    static func noActivity(_ date: Date, now: Date, _ calendar: Calendar) -> String {
        calendar.isDate(date, inSameDayAs: now) ? "No activity today" : "No activity this day"
    }

    static func time(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style).replacingOccurrences(of: "\u{202F}", with: "\u{A0}")
    }

    /// "6:48–7:12 AM", or both halves when they differ.
    static func times(_ start: Date, _ end: Date, _ zone: TimeZone) -> String {
        let first = time(start, zone), last = time(end, zone)
        let half = last.split(separator: "\u{A0}").last.map(String.init) ?? ""
        let shared = last.contains("\u{A0}") && first.hasSuffix("\u{A0}" + half)
        return "\(shared ? String(first.dropLast(half.count + 1)) : first)–\(last)"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func day(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day().year()
        style.timeZone = zone
        return date.formatted(style)
    }

    static func distance(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func offset(_ zone: TimeZone, at date: Date) -> String {
        let minutes = zone.secondsFromGMT(for: date) / 60
        let hours = "UTC\(minutes < 0 ? "−" : "+")\(abs(minutes) / 60)"
        return minutes % 60 == 0 ? hours : hours + String(format: ":%02d", abs(minutes) % 60)
    }
}
