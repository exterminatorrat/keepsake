import SwiftUI

enum MapStyleTokens {
    static let memberSnap = Animation.spring(duration: 0.43, bounce: 0.04)
    static let memberPresentation = Animation.easeOut(duration: 0.25)
    static let detentSnap = Animation.spring(duration: 0.38, bounce: 0.08)
    static let mapReveal = Animation.easeOut(duration: 0.2)
    static let cameraDeparture = Animation.easeInOut(duration: 0.85)
    static let cameraArrival = Animation.easeInOut(duration: 1.25)
    static let cameraDepartureTime: Duration = .milliseconds(850)
    static let cameraArrivalTime: Duration = .milliseconds(1_250)
    static let circleOpen = Animation.easeOut(duration: 0.21)
    static let circleClose = Animation.easeOut(duration: 0.18)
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
    static let cardRadius: CGFloat = 28
    static let expandedRadius: CGFloat = 30
    static let pickerRadius: CGFloat = 22
    static let settingsRowRadius: CGFloat = 16
    static let cardInset: CGFloat = 10
    static let pageGutter: CGFloat = 14
    static let headerHead = Font.title2.weight(.bold)
    static let rowHead = Font.body.weight(.semibold)
    static let rowDetail = Font.subheadline
    static let clock = Font.footnote.weight(.semibold)
}
