import CoreText
import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32, _ opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }

    static let ink = Design.Palette.ink
    static let surface = Design.Palette.surface
    static let quiet = Design.Palette.secondary
    static let grabber = Design.Palette.grabber
    static let teal = Design.Palette.action
    static let mint = Design.Palette.tint
}

@MainActor
enum NunitoSans {
    private struct Key: Hashable { let size, weight: Int }
    private static var fonts: [Key: UIFont] = [:]
    private static let descriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "NunitoSans", withExtension: "ttf") else { return nil }
        return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    }()

    static func font(_ size: CGFloat, _ weight: CGFloat) -> UIFont {
        // Tenths of a point, so a font that grows with a finger doesn't fill the cache.
        let key = Key(size: Int((size * 10).rounded()), weight: Int(weight))
        if let font = fonts[key] { return font }
        let size = CGFloat(key.size) / 10
        let font: UIFont
        if let descriptor {
            let axes = [0x6F70_737A: min(12, max(6, size)), 0x7767_6874: min(1000, weight)] as [NSNumber: CGFloat]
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

private struct CatalogText: ViewModifier {
    @ScaledMetric private var scale: CGFloat
    @Environment(\.legibilityWeight) private var legibility
    let size: CGFloat
    let weight: CGFloat
    let color: Color
    let line: CGFloat
    let tracking: CGFloat
    let wraps: Bool

    init(size: CGFloat, weight: CGFloat, color: Color, line: CGFloat, tracking: CGFloat,
         wraps: Bool, relativeTo: Font.TextStyle) {
        _scale = ScaledMetric(wrappedValue: 1, relativeTo: relativeTo)
        self.size = size
        self.weight = weight
        self.color = color
        self.line = line
        self.tracking = tracking
        self.wraps = wraps
    }

    func body(content: Content) -> some View {
        let font = NunitoSans.font(size * scale, weight + (legibility == .bold ? 100 : 0))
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
    func type(_ role: Design.TypeRole, _ color: Color = .ink, wraps: Bool = true) -> some View {
        let spec = role.spec
        return modifier(CatalogText(size: spec.size, weight: spec.weight, color: color, line: spec.line,
                                    tracking: spec.tracking, wraps: wraps, relativeTo: spec.relativeTo))
    }

    func inter(_ size: CGFloat, _ weight: CGFloat, _ color: Color = .ink, line: CGFloat? = nil,
               tracking: CGFloat = 0, wraps: Bool = false) -> some View {
        let role: Design.TypeRole = switch size {
        case 24...: .name
        case 21..<24: .heading
        case 19..<21: .title
        case 16.5..<19: .row
        case 15..<16.5: weight >= 630 ? .button : .body
        case 14..<15: .caption
        case 12..<14: .meta
        default: .tab
        }
        return type(role, color, wraps: wraps)
    }

    func mapType(_ role: Design.TypeRole) -> some View { type(role) }

    func raised(_ shadow: Design.Shadow, enabled: Bool = true) -> some View {
        let layers = shadow.layers
        let first = layers[0]
        let second = layers.dropFirst().first ?? (color: .clear, radius: 0, y: 0)
        return compositingGroup()
            .shadow(color: enabled ? first.color : .clear, radius: first.radius, y: first.y)
            .shadow(color: enabled ? second.color : .clear, radius: second.radius, y: second.y)
    }

    /// A design file blurs twice as far as SwiftUI's radius.
    func shade(_ hex: UInt32, _ opacity: Double, y: CGFloat, blur: CGFloat) -> some View {
        // As one shape, or every picture and word inside would cast its own shadow.
        compositingGroup().shadow(color: Color(hex: hex, opacity), radius: blur / 2, y: y)
    }

    func card(_ radius: CGFloat = Design.Radius.row, fill: Color = .surface, border: Color? = nil, width: CGFloat = 1) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .circular)
                .fill(fill)
                .raised(.row, enabled: border == nil)
                .overlay {
                    if let border {
                        RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(border, lineWidth: width)
                    }
                }
        }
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

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                if configuration.isPressed && enabled {
                    Design.Palette.ink.opacity(0.08).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
            .animation(reduceMotion ? nil : Design.Motion.press, value: configuration.isPressed)
    }
}

/// `t` from 0 to 1 between two values of the design.
func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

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
