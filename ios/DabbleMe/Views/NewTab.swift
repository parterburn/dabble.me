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
    /// Without the plus once that's on the bar as a view of its own (`FixedPlus`).
    /// Drawn once for each look, so the tab bar isn't handed a new picture each time it's updated.
    static func icon(dark: Bool, hasPlus: Bool) -> UIImage {
        if hasPlus { return dark ? darkIcon : lightIcon }
        return dark ? darkDisc : lightDisc
    }
    private static let lightIcon = drawnIcon(dark: false, hasPlus: true)
    private static let darkIcon = drawnIcon(dark: true, hasPlus: true)
    private static let lightDisc = drawnIcon(dark: false, hasPlus: false)
    private static let darkDisc = drawnIcon(dark: true, hasPlus: false)
    static let plusSide: CGFloat = 15

    private static func drawnIcon(dark: Bool, hasPlus: Bool, side: CGFloat = 62) -> UIImage {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        let olive = (UIColor(named: "AccentColor") ?? .systemGreen).resolvedColor(with: traits)
        let ink = (UIColor(named: "OnAccent") ?? .white).resolvedColor(with: traits)
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(size: bounds.size).image { context in
            olive.setFill()
            context.cgContext.fillEllipse(in: bounds)
            guard hasPlus else { return }
            let plus = plusSide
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
    /// Whether the plus is on the bar by itself: then the icon goes without.
    let plusPlaced: (Bool) -> Void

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
        context.coordinator.plus.isOn = isOn
        context.coordinator.plus.placed = plusPlaced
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
        private var pan: UIPanGestureRecognizer?
        let plus = FixedPlus()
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
            // Any scroll can shrink the bar or open it: the plus follows.
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
            pan.cancelsTouchesInView = false
            pan.delegate = self
            found.window?.addGestureRecognizer(pan)
            self.pan = pan
            plus.bar = found
            plus.follow()
        }

        @objc private func panned() { plus.follow() }

        @objc private func tapped() {
            currentTapped()
            plus.follow()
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
            if gestureRecognizer === pan { return true }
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

/// The plus on New, as a view of its own on the tab bar. iOS scales a tab's whole icon down as the
/// bar shrinks (62pt to 48pt): the olive disc goes with it, and this stays the size it is.
@MainActor
final class FixedPlus: NSObject {
    var isOn = false { didSet { if isOn != oldValue { follow() } } }
    var placed: (Bool) -> Void = { _ in }
    weak var bar: UITabBar?
    private var isPlaced = false
    private var link: CADisplayLink?
    private var until: CFTimeInterval = 0

    private let view: UIImageView = {
        let view = UIImageView(image: UIImage(named: "slab-plus")?.withRenderingMode(.alwaysTemplate))
        view.tintColor = UIColor(named: "OnAccent") ?? .white
        view.contentMode = .scaleAspectFit
        view.bounds = CGRect(x: 0, y: 0, width: NewTab.plusSide, height: NewTab.plusSide)
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.layer.zPosition = 1
        return view
    }()

    /// Keeps the plus on New for the next few seconds, as long as a flick may go on moving the bar.
    /// iOS doesn't say when it shrinks or opens.
    func follow() {
        until = CACurrentMediaTime() + 4
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        place()
        if CACurrentMediaTime() > until {
            link?.invalidate()
            link = nil
        }
    }

    private func place() {
        guard isOn, let bar, let frame = newFrame(in: bar) else {
            view.isHidden = true
            if isPlaced {
                isPlaced = false
                placed(false) // back on the icon
            }
            return
        }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        if view.superview !== bar { bar.addSubview(view) }
        if view.isHidden || !isPlaced {
            view.isHidden = false
            view.center = center
        } else if abs(view.center.x - center.x) > 0.5 || abs(view.center.y - center.y) > 0.5 {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.view.center = center
            }
        }
        if !isPlaced {
            isPlaced = true
            placed(true)
        }
    }

    /// Where iOS has New just now.
    private func newFrame(in bar: UITabBar) -> CGRect? {
        guard #available(iOS 27.0, *), let controller = tabBarController(of: bar),
              let id = controller.prominentTabIdentifier, let tab = controller.tab(forIdentifier: id),
              let frame = tab.frame(in: bar), frame.width > 0 else { return nil }
        return frame
    }

    private func tabBarController(of bar: UITabBar) -> UITabBarController? {
        var responder: UIResponder? = bar
        while let next = responder?.next {
            if let controller = next as? UITabBarController { return controller }
            responder = next
        }
        return bar.delegate as? UITabBarController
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
