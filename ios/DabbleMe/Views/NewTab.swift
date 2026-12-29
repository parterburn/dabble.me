import SwiftUI
import UIKit

/// New Entry as a circle of its own at the end of the iPhone's tab bar, on every tab. It's a tab
/// only to iOS: a tap opens the composer and the tab showing stays (`MainTabs`). Reading down, iOS
/// shrinks the bar to the current tab's button at the left, with this still at the right.
@MainActor
enum NewTab {
    /// From iOS 27 (which has a role for a tab set apart), on a phone's width. Elsewhere the
    /// Journal keeps a + of its own, floating at the bottom right. (iOS 26 sets only Search's role
    /// apart, and expects a search page behind it.)
    static func isShown(in sizeClass: UserInterfaceSizeClass?) -> Bool {
        guard sizeClass == .compact else { return false }
        if #available(iOS 27.0, *) { return true }
        return false
    }

    /// What sets the tab apart.
    static var role: TabRole? {
        if #available(iOS 27.0, *) { return .prominent }
        return nil
    }

    /// The plus on an olive disc that fills the circle, as an image that keeps its own colors:
    /// iOS paints a tab's plain icon black. 62pt is the circle's own size: any smaller leaves a ring.
    /// Drawn once for each look, so the tab bar isn't handed a new picture each time it's updated.
    static func icon(dark: Bool) -> UIImage { dark ? darkIcon : lightIcon }
    private static let lightIcon = drawnIcon(dark: false)
    private static let darkIcon = drawnIcon(dark: true)

    private static func drawnIcon(dark: Bool, side: CGFloat = 62) -> UIImage {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        let olive = (UIColor(named: "AccentColor") ?? .systemGreen).resolvedColor(with: traits)
        let ink = (UIColor(named: "OnAccent") ?? .white).resolvedColor(with: traits)
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(size: bounds.size).image { context in
            olive.setFill()
            context.cgContext.fillEllipse(in: bounds)
            let plus: CGFloat = 15
            UIImage(named: "slab-plus")?.withTintColor(ink, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: (side - plus) / 2, y: (side - plus) / 2, width: plus, height: plus))
        }
        .withRenderingMode(.alwaysOriginal)
    }
}

/// Touch and hold on New: SwiftUI has no gesture for a tab, so this listens on the tab bar itself,
/// at the end where New is. `changed` hears true once the hold takes and false when it lifts.
/// `currentTapped` hears a tap at the other end, where the shrunk bar has the current tab's button:
/// iOS opens the bar for it without telling the app.
struct NewTabHold: UIViewRepresentable {
    let isOn: Bool
    let changed: (Bool) -> Void
    let currentTapped: () -> Void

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
        context.coordinator.currentTapped = currentTapped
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
        var currentTapped: () -> Void = {}
        private var tap: UITapGestureRecognizer?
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
            // On the window: the shrunk bar's button may not be inside the bar's own view.
            if let tap { tap.view?.removeGestureRecognizer(tap) }
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            found.window?.addGestureRecognizer(tap)
            self.tap = tap
        }

        @objc private func tapped() { currentTapped() }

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
            let point = touch.location(in: bar)
            let isLeft = point.x <= Self.reach
            let isRight = point.x >= bar.bounds.maxX - Self.reach
            let isRightToLeft = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            if gestureRecognizer === tap { return point.y >= 0 && (isRightToLeft ? isRight : isLeft) }
            return isRightToLeft ? isLeft : isRight
        }

        // Beside the bar's own touches, which slide its selection.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }
}

extension View {
    /// iPhone's tab bar shrinks to the current tab's button while reading down (where New is in the
    /// bar). `opens` brings a shrunk one back: with shrinking not allowed, iOS shows it in full.
    @ViewBuilder
    func shrinksTabBar(_ shrinks: Bool, opens: Bool) -> some View {
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(!shrinks ? .automatic : opens ? .never : .onScrollDown)
        } else {
            self
        }
    }
}
