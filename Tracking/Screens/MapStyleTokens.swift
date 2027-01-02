import SwiftUI
import UIKit

enum Design {
    enum Palette {
        private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
            Color(uiColor: UIColor { traits in
                let hex = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                               blue: CGFloat(hex & 255) / 255, alpha: 1)
            })
        }

        static let surface = adaptive(0xFFFFFF, 0x292835)
        static let canvas = adaptive(0xFCFAFF, 0x1D1D28)
        static let ink = adaptive(0x292435, 0xFAFAFF)
        static let secondary = adaptive(0x716D7B, 0xBEBDC9)
        static let divider = adaptive(0xE8E6ED, 0x424150)
        static let iris = adaptive(0x7569F6, 0xB0AAFA)
        static let action = adaptive(0x695FDD, 0xB0AAFA)
        static let pressed = adaptive(0x5346BE, 0x9D94FA)
        static let tint = adaptive(0xF1F0FE, 0x373548)
        static let onAction = adaptive(0xFFFFFF, 0x1D1D28)
        static let disabled = adaptive(0xF5F4F8, 0x383745)
        static let focus = adaptive(0x5B4AC4, 0xC9C3FF)
        static let live = adaptive(0x16734B, 0x6BDCA1)
        static let driving = adaptive(0x225EA1, 0x88C4FF)
        static let paused = adaptive(0x875509, 0xFFD482)
        static let lowBattery = adaptive(0xAF401F, 0xFFA587)
        static let offline = adaptive(0x625D70, 0xCCC8D9)
        static let sos = adaptive(0xBE1535, 0xFF94A2)
        static let destructive = adaptive(0xAB243D, 0xFF9CAD)
        static let batteryBar = adaptive(0x2DA36B, 0x6BDCA1)
        static let notification = adaptive(0xF05547, 0xFF94A2)
        static let offlineScrim = Color(hex: 0x181521, 0.16)
        static let sheetScrim = Color(hex: 0x181521, 0.49)
        static let modalScrim = Color(hex: 0x181521, 0.69)
        static let grabber = secondary.opacity(0.35)
        static let avatarKeyline = Color.white
        static let memberRings: [Color] = [0x7569F6, 0x3784DC, 0xE46E52, 0x299583, 0xA15BC1, 0x976530]
            .map { Color(hex: $0) }
        static let placeholderCovers: [(sky: UInt32, low: UInt32, sun: UInt32, far: UInt32, near: UInt32)] = [
            (0x9FC3D6, 0xE9F0EE, 0xFFF6DC, 0x6F93A3, 0x2F5D5B), (0xB9D7C6, 0xEFF5E8, 0xFFF3CF, 0x6FA287, 0x2E6048),
            (0xE8C6A8, 0xF9EBDD, 0xFFF8E8, 0xB5806A, 0x6B4A52), (0xA9B8DC, 0xEDE7F1, 0xFFF1E0, 0x7580AE, 0x39426E),
        ]
    }

    enum Space {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 20
        static let xl: CGFloat = 24
        static let section: CGFloat = 32
    }

    enum Radius {
        static let sheet: CGFloat = 28
        static let member: CGFloat = 24
        static let row: CGFloat = 18
        static let settings: CGFloat = 18
        static let picker: CGFloat = 24
        static let tile: CGFloat = 13
        static let field: CGFloat = 16
        static let alert: CGFloat = 24
    }

    enum Size {
        static let referenceWidth: CGFloat = 402
        static let referenceHeight: CGFloat = 874
        static let tap: CGFloat = 44
        static let button: CGFloat = 48
        static let field: CGFloat = 52
        static let tabs: CGFloat = 53
        static let person: CGFloat = 87
        static let portrait: CGFloat = 56
        static let pin: CGFloat = 58
        static let selectedPin: CGFloat = 64
        static let edgeAvatar: CGFloat = 23
        static let grip = CGSize(width: 42, height: 5)
        static let rail: CGFloat = 45
        static let railFade: CGFloat = 114
        static let settingsRow: CGFloat = 70
        static let settingsHeader: CGFloat = 54
        static let settingsSection: CGFloat = 32
        static let pickerRow: CGFloat = 57
        static let pickerAction: CGFloat = 40
        static let mapInset: CGFloat = 14
        static let controlGap: CGFloat = 10
        static let edgeSpacing: CGFloat = 3
        static let edgeMerge: CGFloat = 46
        static let edgeInset: CGFloat = 3
        static let homeRest: CGFloat = 491
        static let homeCompact: CGFloat = 586
        static let memberMiddle: CGFloat = 493
        static let memberCompact: CGFloat = 634
    }

    enum Shadow {
        case sheet, member, row, float, action, tabs

        var layers: [(color: Color, radius: CGFloat, y: CGFloat)] {
            switch self {
            case .sheet: [(Color(hex: 0x211933, 0.125), 12, -4)]
            case .member: [(Color(hex: 0x211933, 0.141), 8.5, 0)]
            case .row: [(Color(hex: 0x352455, 0.051), 8, 3), (Color(hex: 0x352455, 0.024), 2, 1)]
            case .float: [(Color(hex: 0x211933, 0.141), 7, 3), (Color(hex: 0x211933, 0.051), 2, 1)]
            case .action: [(Color(hex: 0x291842, 0.110), 8.5, 4), (Color(hex: 0x291842, 0.039), 2, 1)]
            case .tabs: [(Color(hex: 0x211933, 0.051), 5, -2)]
            }
        }
    }

    enum TypeRole {
        case name, heading, title, row, body, caption, tab, person, listPlace, listTime, clock, settings, button, meta, badge, section, detail

        var spec: (size: CGFloat, line: CGFloat, weight: CGFloat, tracking: CGFloat, relativeTo: Font.TextStyle) {
            switch self {
            case .name: (30, 36, 900, -0.65, .title)
            case .heading: (25, 31, 900, -0.65, .title2)
            case .title: (20, 26, 850, -0.35, .title3)
            case .row: (17, 22, 800, 0, .body)
            case .body: (16, 21, 600, 0, .body)
            case .caption, .detail: (14, 18, 700, 0, .footnote)
            case .tab: (11, 15, 800, 0, .caption2)
            case .person: (19, 23, 900, -0.30, .headline)
            case .listPlace: (16, 21, 500, 0, .body)
            case .listTime: (15, 20, 500, 0, .subheadline)
            case .clock: (16, 21, 900, 0, .body)
            case .settings: (17, 22, 750, 0, .body)
            case .button: (15, 20, 900, 0, .callout)
            case .meta: (13, 18, 700, 0, .footnote)
            case .badge: (10, 15, 850, 0, .caption2)
            case .section: (18, 23, 900, 0, .headline)
            }
        }
    }

    enum Motion {
        static func settle(_ duration: Double) -> Animation { .timingCurve(0.21, 0.82, 0.24, 1, duration: duration) }
        static func out(_ duration: Double) -> Animation { .timingCurve(0, 0, 0.58, 1, duration: duration) }
        static let reduce = Animation.linear(duration: 0.12)
        static let press = out(0.09)
        static let selection = out(0.18)
        static let alert = out(0.18)
        static let tabHalf = 0.16
    }
}

enum MapStyleTokens {
    static let memberSnap = Animation.spring(duration: 0.43, bounce: 0.04)
    static let chromeExit = Animation.easeIn(duration: 0.1)
    static let chromeEnter = Animation.easeOut(duration: 0.15)
    static let detentSnap = Animation.spring(duration: 0.38, bounce: 0.08)
    static let mapReveal = Animation.easeOut(duration: 0.2)
    static func cameraFlightTime(_ travel: Double) -> Double { 0.9 + travel * 1.55 }
    static let cameraFrameInterval: Duration = .milliseconds(33)
    static let circleOpen = Animation.easeOut(duration: 0.21)
    static let circleClose = Animation.easeOut(duration: 0.18)
    static let circleRevealOffset: CGFloat = -12
    static let settingsOpen = Animation.easeOut(duration: 0.43)
    static let settingsClose = Animation.easeIn(duration: 0.20)
    static let sheetScrim = Design.Palette.sheetScrim
    static let modalScrim = Design.Palette.modalScrim
    static let mapLoading = Design.Palette.canvas
    static let edgeRing = Color.surface
    static let cardSurface = Design.Palette.canvas
    static let sheetSurface = Design.Palette.canvas
    static let staleArea = Design.Palette.paused.opacity(0.12)
    static let staleOutline = Design.Palette.paused.opacity(0.4)
    static let cardRadius = Design.Radius.member
    static let expandedRadius = Design.Radius.member
    static let pickerRadius = Design.Radius.picker
    static let cardInset = Design.Space.lg
    static let pageGutter: CGFloat = 10
    static let pinTarget = Design.Size.selectedPin
    static let mapAvatarDiameter = Design.Size.pin
    static let memberTitleCompact: CGFloat = 30
    static let memberTitleExpanded: CGFloat = 30
    static let memberTitleWeight: CGFloat = 900
}
