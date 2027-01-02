import SwiftUI

enum MapStyleTokens {
    enum TypeRole {
        case heading, row, detail, clock

        var spec: (size: CGFloat, weight: CGFloat, relativeTo: Font.TextStyle) {
            switch self {
            case .heading: (22, 740, .title2)
            case .row: (16.5, 650, .body)
            case .detail: (13.5, 510, .subheadline)
            case .clock: (12.4, 710, .footnote)
            }
        }
    }

    static let memberSnap = Animation.spring(duration: 0.43, bounce: 0.04)
    static let chromeExit = Animation.easeIn(duration: 0.1)
    static let chromeEnter = Animation.easeOut(duration: 0.15)
    static let detentSnap = Animation.spring(duration: 0.38, bounce: 0.08)
    static let mapReveal = Animation.easeOut(duration: 0.2)
    static func cameraFlightTime(_ travel: Double) -> Double { 0.9 + travel * 1.55 }
    static let cameraFrameInterval: Duration = .milliseconds(33)
    static let circleOpen = Animation.easeOut(duration: 0.21)
    static let circleClose = Animation.easeOut(duration: 0.18)
    static let circleConfirmationTime: Duration = .milliseconds(180)
    static let circleRevealOffset: CGFloat = -12
    static let settingsOpen = Animation.easeOut(duration: 0.43)
    static let settingsClose = Animation.easeIn(duration: 0.20)
    static let sheetScrim = Color(hex: 0x212530, 0.27)
    static let modalScrim = Color(hex: 0x212530, 0.40)
    static let mapLoading = Color(hex: 0xE5EBE4)
    static let edgeRing = Color.surface
    static let cardSurface = Color(hex: 0xFCFCFE)
    static let sheetSurface = Color(hex: 0xF6F6F8)
    static let settingsSurface = Color(hex: 0xF4F4F8)
    static let settingsRow = Color(hex: 0xFBFBFD)
    static let settingsRule = Color(hex: 0xEEEEF3)
    static let staleArea = Color(hex: 0x75481A, 0.12)
    static let staleOutline = Color(hex: 0x75481A, 0.4)
    static let cardRadius: CGFloat = 28
    static let expandedRadius: CGFloat = 30
    static let pickerRadius: CGFloat = 22
    static let settingsRowRadius: CGFloat = 16
    static let cardInset: CGFloat = 10
    static let pageGutter: CGFloat = 14
    static let pinTarget: CGFloat = 60
    static let mapAvatarDiameter: CGFloat = 60
    static let memberTitleCompact: CGFloat = 25
    static let memberTitleExpanded: CGFloat = 32
    static let memberTitleWeight: CGFloat = 760
}

private struct MapTypography: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: CGFloat

    init(_ role: MapStyleTokens.TypeRole) {
        let spec = role.spec
        _size = ScaledMetric(wrappedValue: spec.size, relativeTo: spec.relativeTo)
        weight = spec.weight
    }

    func body(content: Content) -> some View {
        content.font(Font(Inter.font(size, weight)))
    }
}

extension View {
    func mapType(_ role: MapStyleTokens.TypeRole) -> some View {
        modifier(MapTypography(role))
    }
}
