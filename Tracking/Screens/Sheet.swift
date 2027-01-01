import SwiftUI
import UIKit

/// Where the design's 874 point tall boards put things on this screen.
struct Stage: Equatable {
    let size: CGSize
    /// Top rows move down by this much to clear the status bar.
    let top: CGFloat
    /// Where the controls over the map start.
    let controls: CGFloat
    /// What the home indicator needs, at least 8.
    let bottom: CGFloat

    /// The first boards were drawn without a status bar, and pictures of those pages leave it out too.
    init(size: CGSize, insets: EdgeInsets, isBoard: Bool = false) {
        self.size = size
        top = isBoard ? 0 : max(0, insets.top - 24)
        controls = max(24, insets.top)
        bottom = max(8, insets.bottom)
    }

    static let control: CGFloat = 44
    /// How large everyone's face on the map is.
    var pin: MapPin.Size { size.height < 700 ? .snug : .usual }
    /// The tabs, with what the home indicator needs.
    var tabs: CGFloat { max(49 + bottom, 64) }
    var tabBar: CGFloat { size.height - tabs }

    /// The one panel over the map, about the group or about someone.
    /// Lowest, a row of faces stands over the tabs. At full height a strip of the map still shows under the controls.
    var home: Panel.Heights {
        let middle = tabBar - 359
        return Panel.Heights(low: tabBar - 180, middle: middle, full: min(controls + 56, middle - 100))
    }
}

/// The swipe from the left edge, for something that lies in the same screen as what it came from.
struct EdgeSwipe: UIViewRepresentable {
    let action: () -> Void

    func makeUIView(context: Context) -> Strip { Strip() }
    func updateUIView(_ view: Strip, context: Context) { view.action = action }

    final class Strip: UIView, UIGestureRecognizerDelegate {
        var action: () -> Void = {}
        private lazy var edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(swiped))

        /// On the window, because the finger lands on the map or on the panel and never on this.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            edge.view?.removeGestureRecognizer(edge)
            edge.edges = .left
            edge.delegate = self
            window?.addGestureRecognizer(edge)
        }

        override func willMove(toWindow new: UIWindow?) {
            super.willMove(toWindow: new)
            if new == nil { edge.view?.removeGestureRecognizer(edge) }
        }

        @objc private func swiped() {
            guard edge.state == .ended, let window else { return }
            if edge.translation(in: window).x > 60 || edge.velocity(in: window).x > 300 { action() }
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    }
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
