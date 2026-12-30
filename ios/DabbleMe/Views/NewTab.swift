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

    /// The circle on the bar: what iOS makes its own in the shrunk bar (from 62pt in the full one).
    static let side: CGFloat = 48

    /// Where New is, for a menu to open over it.
    @MainActor
    struct Place {
        let view: UIView
        let rect: CGRect

        /// iOS's own list of choices, above New with its arrow at it. (SwiftUI's `confirmationDialog`
        /// can't say which side it opens on: a short list went beside New, over the tabs.)
        func offer(_ choices: [(name: String, pick: () -> Void)], title: String) {
            guard var top = view.window?.rootViewController else { return }
            while let over = top.presentedViewController { top = over }
            let list = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
            for choice in choices { list.addAction(UIAlertAction(title: choice.name, style: .default) { _ in choice.pick() }) }
            list.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            list.popoverPresentationController?.sourceView = view
            list.popoverPresentationController?.sourceRect = rect
            list.popoverPresentationController?.permittedArrowDirections = .down
            top.present(list, animated: true)
        }
    }

    /// The plus on an olive disc, as an image that keeps its own colors: iOS paints a tab's plain
    /// icon black. Drawn once for each look, so the tab bar isn't handed a new picture each time
    /// it's updated.
    static func icon(dark: Bool) -> UIImage { dark ? darkIcon : lightIcon }
    private static let lightIcon = drawnIcon(dark: false)
    private static let darkIcon = drawnIcon(dark: true)

    private static func drawnIcon(dark: Bool) -> UIImage {
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        let olive = (UIColor(named: "AccentColor") ?? .systemGreen).resolvedColor(with: traits)
        let ink = (UIColor(named: "OnAccent") ?? .white).resolvedColor(with: traits)
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(size: bounds.size).image { context in
            olive.setFill()
            context.cgContext.fillEllipse(in: bounds)
            let plus: CGFloat = 16
            UIImage(named: "slab-plus")?.withTintColor(ink, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: (side - plus) / 2, y: (side - plus) / 2, width: plus, height: plus))
        }
        .withRenderingMode(.alwaysOriginal)
    }
}

/// Touch and hold on New: SwiftUI has no gesture for a tab, so this listens on the tab bar itself,
/// at the end where New is. `changed` hears where New is once the hold takes, and nil when it lifts.
/// `currentTapped` hears a tap at the other end, where the shrunk bar has the current tab's button:
/// iOS opens the bar for it without telling the app.
/// It also opens the shrunk bar a little way into scrolling up (`open`), on every tab and any
/// page in one: iOS by itself waits for the top of the page.
struct NewTabHold: UIViewRepresentable {
    let isOn: Bool
    /// Changes to open the shrunk bar right away.
    let opens: Int
    /// New tapped, where it's the app's own button. (Over iOS's, the tab's selection says so.)
    let tapped: () -> Void
    let changed: (NewTab.Place?) -> Void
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
        context.coordinator.tappedNew = tapped
        context.coordinator.button.setImage(NewTab.icon(dark: context.environment.colorScheme == .dark), for: .normal)
        context.coordinator.attach(in: view.window)
        context.coordinator.placeSoon()
        if context.coordinator.opens != opens {
            context.coordinator.opens = opens
            context.coordinator.open()
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.stopListening() }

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
        var changed: (NewTab.Place?) -> Void = { _ in }
        var currentTapped: () -> Void = {}
        private var hiding: NSKeyValueObservation?
        private var hold: UILongPressGestureRecognizer?
        private var tap: UITapGestureRecognizer?
        private var pan: UIPanGestureRecognizer?
        var opens = 0
        /// On iPhone Duo closed the tabs stand at the side, and New under them: drawn outside the
        /// bar, at `side` already, so it's left to iOS. (What the bar itself has there is a spare
        /// circle, never shown, a little to the right of it.)
        private var isAtTheSide: Bool { bar.map { $0.bounds.height > $0.bounds.width } ?? false }
        /// iOS's New there, last touched.
        private weak var sideNew: UIView?
        /// iOS's own circle for New, kept clear under `button`.
        private weak var circle: UIView?
        lazy var button: UIButton = {
            let button = UIButton(type: .custom)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.accessibilityLabel = "New Entry"
            button.layer.zPosition = 1
            button.addAction(UIAction { [weak self] _ in self?.tappedNew() }, for: .touchUpInside)
            return button
        }()
        var tappedNew: () -> Void = {}
        /// How far up the page a finger has scrolled since it last went down it.
        private var scrolledUp: CGFloat = 0
        /// Whether iOS may have shrunk the bar since it was last opened. (Not told by which way the
        /// finger went: dragging the Journal's scroller down goes down the page.)
        private var mayBeShrunk = true
        private var closing: Task<Void, Never>?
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
            if let hold { hold.view?.removeGestureRecognizer(hold) }
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
            hold.minimumPressDuration = 0.4
            hold.cancelsTouchesInView = false // with no templates, a hold ends as a tap on `button`
            hold.delegate = self
            found.addGestureRecognizer(hold)
            self.hold = hold
            // On the window: the shrunk bar's button may not be inside the bar's own view.
            if let tap { tap.view?.removeGestureRecognizer(tap) }
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            found.window?.addGestureRecognizer(tap)
            self.tap = tap
            // On the window too: every page of every tab scrolls under it.
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
            pan.cancelsTouchesInView = false
            pan.delegate = self
            found.window?.addGestureRecognizer(pan)
            self.pan = pan
            placeSoon()
        }

        /// Signed out: the window outlives the tab bar.
        func stopListening() {
            search?.cancel()
            for recognizer in [tap, pan, hold] { recognizer.map { $0.view?.removeGestureRecognizer($0) } }
        }

        /// Follows the finger rather than the page, which also moves as its rows load. A flick
        /// counts for as far as it will carry.
        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began:
                place()
                allowShrinking()
                moved(pan.translation(in: pan.view).y)
            case .changed:
                moved(pan.translation(in: pan.view).y)
            case .ended:
                moved(pan.velocity(in: pan.view).y * 0.5)
            default: break
            }
            pan.setTranslation(.zero, in: pan.view)
        }

        private func moved(_ distance: CGFloat) {
            guard mayBeShrunk else { return }
            scrolledUp = max(scrolledUp + distance, 0)
            if scrolledUp > 60 { open() }
        }

        /// iOS shows the bar in full while it isn't allowed to shrink, so for a moment it isn't.
        /// (On the controller itself: through SwiftUI, each change redraws every tab, mid-scroll.)
        func open() {
            scrolledUp = 0
            mayBeShrunk = false
            guard #available(iOS 26.0, *), isOn, let tabs = tabBarController else { return }
            tabs.tabBarMinimizeBehavior = .never
            closing?.cancel()
            closing = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700)) // it's open by then
                if !Task.isCancelled { self?.allowShrinking() }
            }
        }

        private func allowShrinking() {
            closing?.cancel()
            mayBeShrunk = true
            guard #available(iOS 26.0, *), isOn, let tabs = tabBarController else { return }
            if tabs.tabBarMinimizeBehavior != .onScrollDown { tabs.tabBarMinimizeBehavior = .onScrollDown }
        }

        private var tabBarController: UITabBarController? {
            var responder: UIResponder? = bar
            while let next = responder?.next {
                if let controller = next as? UITabBarController { return controller }
                responder = next
            }
            return bar?.delegate as? UITabBarController
        }

        @objc private func tapped() { currentTapped() }

        /// New as a button of the app's own (`button`), over where iOS has it: iOS's circle is
        /// glass that grows and shrinks with the bar, and there's no setting for its size. That
        /// one's found by its place, the round view at the bar's end, and kept clear. Should iOS
        /// ever build the bar another way, New is just iOS's own.
        func placeSoon() {
            Task { [weak self] in
                for wait in [0, 300, 1000] { // the bar's laid out by the last
                    try? await Task.sleep(for: .milliseconds(wait))
                    self?.place()
                }
            }
        }

        private func place() {
            guard isOn, let bar, !isAtTheSide else {
                if let circle { show(circle, true) }
                circle = nil
                // At the side, New isn't in the bar: heard from the window.
                if let hold, let host = isAtTheSide ? bar?.window : bar, hold.view !== host { host.addGestureRecognizer(hold) }
                button.removeFromSuperview()
                return
            }
            let isRightToLeft = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let found = bar.subviews.first {
                $0 !== button && abs($0.bounds.width - $0.bounds.height) < 1
                    && $0.bounds.width > NewTab.side - 1 && $0.bounds.width < Self.reach
                    && ($0.center.x > bar.bounds.midX) != isRightToLeft
            }
            guard let found else {
                // Its place has gone with a bar iOS has rebuilt.
                if circle?.window == nil { circle = nil; button.removeFromSuperview() }
                return
            }
            show(found, false)
            // Beside the bar, not in it: iOS squeezes all of the bar a little each time it shrinks.
            let host = tabBarController?.view ?? bar
            guard found !== circle || button.superview !== host else { return }
            circle = found
            button.removeFromSuperview()
            host.addSubview(button)
            button.alpha = bar.isHidden ? 0 : 1
            // An open entry puts the bar away while it's read: New goes with it.
            hiding = bar.observe(\.isHidden) { [weak self] bar, _ in
                MainActor.assumeIsolated {
                    let alpha: CGFloat = bar.isHidden ? 0 : 1
                    UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self?.button.alpha = alpha }
                }
            }
            if let hold { button.addGestureRecognizer(hold) } // it hears only touches in its own view
            NSLayoutConstraint.activate([
                button.centerXAnchor.constraint(equalTo: found.centerXAnchor),
                button.centerYAnchor.constraint(equalTo: found.centerYAnchor),
                button.widthAnchor.constraint(equalToConstant: NewTab.side),
                button.heightAnchor.constraint(equalToConstant: NewTab.side),
            ])
        }

        /// What's in the circle too: as the bar shrinks, iOS changes one into the other in a view of
        /// its own, over everything, where the circle's own alpha doesn't count and theirs does.
        private func show(_ circle: UIView, _ shows: Bool) {
            let alpha: CGFloat = shows ? 1 : 0
            for view in [circle] + circle.subviews where view.alpha != alpha { view.alpha = alpha }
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
            case .began: changed(place(of: hold))
            case .ended, .cancelled, .failed: changed(nil)
            default: break
            }
        }

        /// New's place on the screen: the app's own button, or, should iOS be showing its own, the finger's.
        private func place(of hold: UIGestureRecognizer) -> NewTab.Place? {
            if isAtTheSide { return sideNew.map { NewTab.Place(view: $0, rect: $0.bounds) } }
            if button.window != nil { return NewTab.Place(view: button, rect: button.bounds) }
            guard let bar else { return nil }
            let finger = hold.location(in: bar)
            return NewTab.Place(view: bar, rect: CGRect(origin: finger, size: .zero).insetBy(dx: -NewTab.side / 2, dy: -NewTab.side / 2))
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard isOn, let bar else { return false }
            if gestureRecognizer === pan { return isPage(touch.view) }
            if isAtTheSide {
                guard gestureRecognizer === hold, let new = touch.view, isNewAtTheSide(new, bar) else { return false }
                sideNew = new
                return true
            }
            let point = touch.location(in: bar)
            let isLeft = point.x <= Self.reach
            let isRight = point.x >= bar.bounds.maxX - Self.reach
            let isRightToLeft = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            guard point.y >= 0 else { return false }
            if gestureRecognizer === tap { return isRightToLeft ? isRight : isLeft }
            return isRightToLeft ? isLeft : isRight
        }

        /// The round one of the views over the bar's place (the tabs are taller than they're wide).
        private func isNewAtTheSide(_ touched: UIView, _ bar: UITabBar) -> Bool {
            let size = touched.bounds.size
            return abs(size.width - size.height) < 1 && abs(size.width - NewTab.side) < 2
                && bar.bounds.intersects(bar.convert(touched.bounds, from: touched))
        }

        /// Whether a touch there scrolls a page up and down: not a sheet's, and not a row of pictures.
        private func isPage(_ touched: UIView?) -> Bool {
            var view = touched
            var scrolls = false
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.isScrollEnabled,
                   // A page too short to scroll still gives a little: one opened under a shrunk bar.
                   scroll.alwaysBounceVertical || scroll.contentSize.height > scroll.bounds.height
                       - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom { scrolls = true }
                if current === bar?.window?.rootViewController?.view { return scrolls } // a sheet's are outside it
                view = current.superview
            }
            return false
        }

        // Beside the bar's own touches, which slide its selection.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }
}

extension View {
    /// iPhone's tab bar shrinks to the current tab's button while reading down (where New is in the
    /// bar). `NewTabHold` opens it again on the way up.
    @ViewBuilder
    func shrinksTabBar(_ shrinks: Bool) -> some View {
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(shrinks ? .onScrollDown : .automatic)
        } else {
            self
        }
    }
}
