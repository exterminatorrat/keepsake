import SwiftUI
import UIKit

/// Redraws its content on every frame of a change, so a sheet's parts travel with it.
struct Moving<Content: View>: View, Animatable {
    var value: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content

    nonisolated var animatableData: CGFloat {
        get { value }
        set { value = newValue }
    }

    var body: some View { content(value) }
}

/// Drags a sheet, and leaves its list alone unless the list is at its start and the finger moves down.
struct SheetPan: UIGestureRecognizerRepresentable {
    let shouldBegin: (CGPoint) -> Bool
    let changed: (CGPoint) -> Void
    let ended: (CGPoint, CGPoint) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var shouldBegin: (CGPoint) -> Bool = { _ in false }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            return shouldBegin(pan.velocity(in: nil))
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        context.coordinator.shouldBegin = shouldBegin
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.shouldBegin = shouldBegin
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .changed: changed(pan.translation(in: nil))
        case .ended: ended(pan.translation(in: nil), pan.velocity(in: nil))
        case .cancelled, .failed: ended(.zero, .zero)
        default: break
        }
    }
}

/// Where the design's 874 point tall boards put things on this screen.
struct Stage: Equatable {
    let size: CGSize
    /// Top rows move down by this much to clear the status bar.
    let top: CGFloat
    /// What the home indicator needs, at least 8.
    let bottom: CGFloat

    init(size: CGSize, insets: EdgeInsets) {
        self.size = size
        top = max(0, insets.top - 24)
        bottom = max(8, insets.bottom)
    }

    /// Things that hang from the bottom keep their distance to it.
    private var drop: CGFloat { size.height - Design.Size.referenceHeight + 34 - bottom }

    var tabBar: CGFloat { size.height - Design.Size.tabs - bottom }
    var settingsTop: CGFloat { max(36, top + 20) }
    var homeRest: CGFloat { size.height * Design.Size.homeRest / Design.Size.referenceHeight }
    var homeCompact: CGFloat { size.height * Design.Size.homeCompact / Design.Size.referenceHeight }
    var homeExpanded: CGFloat { max(32, top + 18) }
    var memberDetail: CGFloat {
        max(top + 90, mapChromeTop + Design.Size.tap + Design.Size.memberPortraitOverhang + Design.Space.xs + Design.Space.xxs)
    }
    var memberMiddle: CGFloat { max(size.height * Design.Size.memberMiddle / Design.Size.referenceHeight, memberDetail + 80) }
    var memberCard: CGFloat { max(size.height * Design.Size.memberCompact / Design.Size.referenceHeight, memberMiddle + 60) }
    var memberBar: CGFloat { 796 + drop }
    var chromeTop: CGFloat { max(42, top + 8) }
    var mapChromeTop: CGFloat { chromeTop + Design.Space.xs }
    var mapControlY: CGFloat { memberMiddle - 183 }
    func homeMapControlY(_ rim: CGFloat) -> CGFloat { rim - 181 }
    /// The boards are 402 wide.
    var wide: CGFloat { size.width / Design.Size.referenceWidth }
}

/// Keeps the swipe from the left edge working without a navigation bar.
struct SwipeBack: UIViewControllerRepresentable {
    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

extension View {
    /// A pushed page with the design's own header in place of the system's bar.
    func page(_ fill: Color) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(fill.ignoresSafeArea())
            .background(SwipeBack().frame(width: 0, height: 0))
            .toolbar(.hidden, for: .navigationBar)
    }
}
