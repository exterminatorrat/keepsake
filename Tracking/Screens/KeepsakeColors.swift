import SwiftUI
import UIKit

/// The colors of the location screens, each with a light and a dark value.
enum KeepsakeColor {
    static let accent = pair(0x08776E, 0x4FC4B6)
    static let accentFill = pair(0x08776E, 0x0B7F75)
    static let accentTint = pair(0xDDEFE9, 0x17403B)
    static let attention = pair(0x8A5300, 0xF0B35A)
    static let attentionFill = pair(0x8A5300, 0x8A5300)
    static let quietFill = pair(0x526162, 0x5C6A69)
    static let drive = pair(0x2F5C9E, 0x8FB4EA)
    static let cycle = pair(0x8A5A7A, 0xD3A2C2)
    static let ink = pair(0x172827, 0xF1F6F4)
    static let secondary = pair(0x526162, 0xA9B8B5)
    static let surface = pair(0xFFFFFF, 0x141C1B)
    static let badge = pair(0xF0F3F2, 0x26312F)
    static let divider = pair(0xE4E9E7, 0x2C3836)

    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? color(dark) : color(light) })
    }

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
