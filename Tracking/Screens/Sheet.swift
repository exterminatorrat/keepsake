import SwiftUI
import UIKit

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
    private var drop: CGFloat { size.height - 874 + 34 - bottom }

    var tabBar: CGFloat { size.height - 62 - bottom }
    /// The panel over the group's map. Lowest, only the group's name stands over the tabs.
    var home: Panel.Heights {
        let middle = 449 + drop
        return Panel.Heights(low: tabBar - 82, middle: middle, full: min(229 + top, middle - 100))
    }
    /// The same panel while it is about one person.
    var person: Panel.Heights {
        let full = 132 + top, middle = max(323 + drop, full + 80)
        return Panel.Heights(low: max(563 + drop, middle + 80), middle: middle, full: full)
    }
    /// Without a connection there is nothing above the message to pull up.
    var offline: Panel.Heights {
        let middle = tabBar - 318
        return Panel.Heights(low: tabBar - 82, middle: middle, full: middle)
    }
    /// Where the two buttons of a person start.
    var memberBar: CGFloat { 802 + drop }
    /// The boards are 402 wide.
    var wide: CGFloat { size.width / 402 }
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
