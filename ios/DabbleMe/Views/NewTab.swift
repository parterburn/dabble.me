import SwiftUI
import UIKit

/// New Entry as a circle of its own at the end of the iPhone's tab bar, on every tab. It's a tab
/// only to iOS: a tap opens the composer and the tab showing stays (`MainTabs`). Reading down, iOS
/// shrinks the bar to the current tab's button at the left, with this still at the right.
enum NewTab {
    /// From iOS 26 (whose bar has a circle to give), on a phone's width. Elsewhere the Journal
    /// keeps a + of its own, floating at the bottom right.
    static func isShown(in sizeClass: UserInterfaceSizeClass?) -> Bool {
        guard sizeClass == .compact else { return false }
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// What sets the tab apart: iOS 27 has a role for it. On iOS 26 only Search's role does it
    /// (the real Search tab doesn't use the role, so the circle's free).
    static var role: TabRole? {
        if #available(iOS 27.0, *) { return .prominent }
        return .search
    }

    /// The plus on an olive disc that fills the circle, as an image that keeps its own colors:
    /// iOS paints a tab's plain icon black.
    static func icon(dark: Bool, side: CGFloat = 48) -> UIImage {
        #if DEBUG
        // TEMPORARY, to compare in the simulator: -DabbleDebugNewTabSide 62, or 0 for the plain icon.
        let asked = UserDefaults.standard.object(forKey: "DabbleDebugNewTabSide") as? String
        if asked == "0", let plain = UIImage(named: "slab-plus") { return plain }
        let side = asked.flatMap(Double.init).map { CGFloat($0) } ?? side
        #endif
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        let olive = (UIColor(named: "AccentColor") ?? .systemGreen).resolvedColor(with: traits)
        let ink = (UIColor(named: "OnAccent") ?? .white).resolvedColor(with: traits)
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(size: bounds.size).image { context in
            olive.setFill()
            context.cgContext.fillEllipse(in: bounds)
            let plus: CGFloat = 20
            UIImage(named: "slab-plus")?.withTintColor(ink, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: (side - plus) / 2, y: (side - plus) / 2, width: plus, height: plus))
        }
        .withRenderingMode(.alwaysOriginal)
    }
}

/// Touch and hold on New: SwiftUI has no gesture for a tab, so this listens on the tab bar itself,
/// at the end where New is. `changed` hears true once the hold takes and false when it lifts.
struct NewTabHold: UIViewRepresentable {
    let isOn: Bool
    let changed: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.isOn = isOn
        context.coordinator.changed = changed
        context.coordinator.attach(in: view.window)
    }

    /// Knows when it's in a window, which is where the tab bar is found.
    private final class Probe: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            coordinator?.attach(in: window)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isOn = false
        var changed: (Bool) -> Void = { _ in }
        private weak var bar: UITabBar?
        private var search: Task<Void, Never>?
        /// The circle's width with the bar's side margin and a little slack.
        private static let reach: CGFloat = 92

        /// The bar can come a moment after this view does: looked for a few times.
        func attach(in window: UIWindow?) {
            guard bar?.window == nil, let window else { return }
            search?.cancel()
            search = Task { [weak self, weak window] in
                for _ in 0..<20 {
                    guard !Task.isCancelled, let self, let window else { return }
                    if let found = Self.tabBar(in: window) { return self.listen(on: found) }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        }

        private func listen(on found: UITabBar) {
            guard found !== bar else { return }
            bar = found
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
            hold.minimumPressDuration = 0.4
            hold.delegate = self
            found.addGestureRecognizer(hold)
        }

        private static func tabBar(in view: UIView) -> UITabBar? {
            if let bar = view as? UITabBar { return bar }
            for child in view.subviews {
                if let bar = tabBar(in: child) { return bar }
            }
            return nil
        }

        @objc private func held(_ hold: UILongPressGestureRecognizer) {
            switch hold.state {
            case .began: changed(true)
            case .ended, .cancelled, .failed: changed(false)
            default: break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard isOn, let bar else { return false }
            let x = touch.location(in: bar).x
            return bar.effectiveUserInterfaceLayoutDirection == .rightToLeft ? x <= Self.reach : x >= bar.bounds.maxX - Self.reach
        }

        // Beside the bar's own touches, which slide its selection.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }
}

extension View {
    /// iPhone's tab bar shrinks to the current tab's button while reading down (iOS 26 and up).
    @ViewBuilder
    func shrinksTabBar(_ shrinks: Bool) -> some View {
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(shrinks ? .onScrollDown : .automatic)
        } else {
            self
        }
    }
}
