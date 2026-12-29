import SwiftUI

/// A trial: a swipe in from the left or right edge of the Journal goes to the view on that side in
/// the row at the top, which is hard to reach. Edges only: the middle is an entry's Actions and the
/// Calendar's months. To drop it, delete this file and the `journalEdgeSwipe` line in `JournalView`.
extension View {
    /// `modes`: the views in the row's order. `isOn`: false beside the entry pane. (An entry, a sheet
    /// or a popover over the page takes the touches itself.)
    func journalEdgeSwipe(_ modes: [JournalMode], mode: Binding<JournalMode>, isOn: Bool) -> some View {
        modifier(JournalEdgeSwipe(modes: modes, mode: mode, isOn: isOn))
    }
}

private struct JournalEdgeSwipe: ViewModifier {
    let modes: [JournalMode]
    @Binding var mode: JournalMode
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.journalBars) private var bars
    @Environment(\.refreshShelf) private var shelf
    @State private var slide = PageSlide()

    func body(content: Content) -> some View {
        content
            // The whole page, even when it's only a spinner: the picture is laid over it.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Sliding(slide: slide))
            .overlay { LeavingPage(slide: slide) }
            .background { EdgePans(isOn: isOn, top: top, moved: moved, ended: ended).accessibilityHidden(true) }
            .onChange(of: mode) { comeIn() }
    }

    /// Where the page starts, down from the top of the screen: under the row (lower while the page
    /// is pulled down to refresh), or under the clock.
    private func top() -> CGFloat { (bars.map { $0.pillsBottom - $0.lift } ?? 0) + (shelf?.gap ?? 0) }

    /// The view on that side of the one showing: the row runs the other way right to left.
    private func neighbor(_ edge: UIRectEdge) -> JournalMode? {
        guard let place = modes.firstIndex(of: mode) else { return nil }
        let next = place + ((edge == .right) == (layoutDirection == .leftToRight) ? 1 : -1)
        return modes.indices.contains(next) ? modes[next] : nil
    }

    private func moved(_ edge: UIRectEdge, by distance: CGFloat) {
        guard !reduceMotion else { return }
        slide.stop()
        // Nothing on that side: a slight give.
        let pull = neighbor(edge) == nil ? 24 * (1 - exp(-distance / 120)) : distance
        slide.x = edge == .left ? pull : -pull
    }

    private func ended(_ edge: UIRectEdge, by distance: CGFloat, speed: CGFloat, on page: UIView?) {
        // (Not once an entry has opened under the finger, or the pane beside it.)
        guard isOn, let page, let next = neighbor(edge),
              speed > 500 || (distance > page.bounds.width / 3 && speed > -200) else {
            slide.settle()
            return
        }
        if !reduceMotion {
            // The page there was goes on out as a picture, and the next comes in right behind it.
            let whole = page.bounds.divided(atDistance: top(), from: .minYEdge).remainder
            let shown = whole.offsetBy(dx: slide.x, dy: 0).intersection(whole)
            // (Not where the Journal has a + of its own, which would be in it: there the next just comes in.)
            let picture = NewTab.isShown(in: .compact)
                ? page.resizableSnapshotView(from: shown, afterScreenUpdates: false, withCapInsets: .zero) : nil
            let width = edge == .left ? whole.width : -whole.width
            slide.next = PageSlide.Leaving(picture: picture, frame: shown.offsetBy(dx: -slide.x, dy: 0), offset: width)
        }
        mode = next // the bold word, its tick, the row and the tab bar all follow this, as for a tap
    }

    /// The new page is there (not before: the last one would be seen in its place): put it beside the
    /// picture of the last, then slide both.
    private func comeIn() {
        guard let leaving = slide.next else { return }
        slide.next = nil
        slide.leaving = leaving
        slide.x -= leaving.offset
        slide.settle()
    }
}

/// How far aside the page is. An object of its own, read only by what moves: as the Journal's own
/// state, each frame of a swipe would redo the whole page.
@MainActor
@Observable
private final class PageSlide: NSObject {
    struct Leaving {
        let id = UUID()
        let picture: UIView?
        let frame: CGRect
        /// From the page that's coming in.
        let offset: CGFloat
    }
    var x: CGFloat = 0
    var leaving: Leaving?
    /// About to leave, once the view has changed.
    @ObservationIgnored var next: Leaving?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var start: CGFloat = 0
    @ObservationIgnored private var time: CGFloat = 0

    /// On to its place, frame by frame: an animation is cut short when the view coming in redraws
    /// itself as it loads (Photos, the first time).
    func settle() {
        link?.invalidate()
        guard x != 0 else { return stop() }
        start = x
        time = 0
        link = CADisplayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    /// No more sliding: the picture goes, and the page is left for a new swipe to move.
    func stop() {
        link?.invalidate()
        link = nil
        leaving = nil
    }

    /// Quick, then easing in, with no bounce. A frame that took long doesn't skip ahead.
    @objc private func step(_ link: CADisplayLink) {
        time += min(link.targetTimestamp - link.timestamp, 1 / 30) * 18
        x = start * (1 + time) * exp(-time)
        guard abs(x) < 0.5 else { return }
        x = 0
        stop()
    }
}

private struct Sliding: ViewModifier {
    let slide: PageSlide
    var offset: CGFloat = 0
    @Environment(\.layoutDirection) private var layoutDirection

    func body(content: Content) -> some View {
        // (Right to left, SwiftUI turns an effect's sideways around, and the finger's isn't.)
        let x = (slide.x + offset) * (layoutDirection == .rightToLeft ? -1 : 1)
        content.modifier(SlideEffect(x: x).ignoredByLayout())
    }
}

/// Only drawn aside: no layout, no content offset, nothing measured again.
private struct SlideEffect: GeometryEffect {
    let x: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: x, y: 0)) }
}

private struct LeavingPage: View {
    let slide: PageSlide

    var body: some View {
        if let leaving = slide.leaving {
            Picture(leaving: leaving)
                .modifier(Sliding(slide: slide, offset: leaving.offset))
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .id(leaving.id)
        }
    }

    private struct Picture: UIViewRepresentable {
        let leaving: PageSlide.Leaving

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            if let picture = leaving.picture {
                picture.frame = leaving.frame
                view.addSubview(picture)
            }
            return view
        }

        func updateUIView(_ view: UIView, context: Context) {}
    }
}

/// Listens at the two edges of the page it's behind.
private struct EdgePans: UIViewRepresentable {
    let isOn: Bool
    let top: () -> CGFloat
    let moved: (UIRectEdge, CGFloat) -> Void
    /// The Journal's own view, or nil if the swipe was called off.
    let ended: (UIRectEdge, _ distance: CGFloat, _ speed: CGFloat, UIView?) -> Void
    /// How far in from the edge a swipe can start. (iOS's own recognizer for this hears only the
    /// outer 5pt or so.) An entry's Actions start from here on.
    static let reach: CGFloat = 20

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: Probe, context: Context) { context.coordinator.pans = self }

    static func dismantleUIView(_ view: Probe, coordinator: Coordinator) { coordinator.listen(on: nil) }

    final class Probe: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            // The Journal's own page, not the window: an entry opened over it keeps its swipe back.
            var above: UIResponder? = self
            while let responder = above, !(responder is UIViewController) { above = responder.next }
            coordinator?.listen(on: (above as? UIViewController)?.view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pans: EdgePans
        private weak var root: UIView?
        private var pan: UIPanGestureRecognizer?
        private var edge = UIRectEdge.left

        init(_ pans: EdgePans) { self.pans = pans }

        func listen(on view: UIView?) {
            guard view !== root || view == nil else { return }
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            root = view
            pan = nil
            guard let view else { return }
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(panned))
            recognizer.maximumNumberOfTouches = 1
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
            pan = recognizer
        }

        /// What scrolls in the view showing (nothing, in an empty one).
        private var page: UIScrollView? {
            func inside(_ view: UIView) -> UIScrollView? {
                if let found = view as? UIScrollView { return found }
                for child in view.subviews {
                    if let found = inside(child) { return found }
                }
                return nil
            }
            return root.flatMap(inside)
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            if pan.state == .began { pan.setTranslation(.zero, in: root) }
            let side: CGFloat = edge == .left ? 1 : -1
            let distance = max(0, pan.translation(in: root).x * side)
            switch pan.state {
            case .began, .changed: pans.moved(edge, distance)
            case .ended: pans.ended(edge, distance, pan.velocity(in: root).x * side, root)
            case .cancelled, .failed: pans.ended(edge, distance, 0, nil)
            default: break
            }
        }

        /// Only from an edge, and on the page itself: not the fast scroller, the row at the top, the
        /// filter's chip or a song's player.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard pans.isOn, recognizer.state == .possible, let root, let touched = touch.view else { return false }
            let point = touch.location(in: root)
            guard point.y > pans.top(), point.x < EdgePans.reach || point.x > root.bounds.width - EdgePans.reach else { return false }
            if let page, !touched.isDescendant(of: page) { return false }
            edge = point.x < EdgePans.reach ? .left : .right
            return true
        }

        /// Sideways, and in from the edge.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let moved = (recognizer as? UIPanGestureRecognizer)?.translation(in: root) else { return false }
            return (edge == .left ? moved.x : -moved.x) > abs(moved.y) * 1.5
        }

        /// An entry's swipe for Actions and the Calendar's months wait to hear it isn't from the edge.
        /// Scrolling up and down doesn't wait.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard other is UIPanGestureRecognizer, let page else { return false }
            return other !== page.panGestureRecognizer && other.view?.isDescendant(of: page) == true
        }
    }
}
