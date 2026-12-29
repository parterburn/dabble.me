import SwiftUI

/// The app's "working on it": three dots that rise and darken one after another, like someone
/// typing. In place of iOS's spinner wherever something's being written, refreshed or
/// uploaded (a prompt, a reflection, a pull down, a photo), since writing is what the app's for.
struct TypingDots: View {
    enum Size {
        case small, regular, large

        var dot: CGFloat {
            switch self {
            case .small: 5
            case .regular: 7
            case .large: 10
            }
        }
    }

    var size: Size = .regular
    /// How far along a pull is (0...1), for a pull to refresh: the dots come in one by one with
    /// it, and start moving once it's let go. Nil: just working.
    var progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || progress.map { $0 < 1 } == true)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: size.dot * 0.7) {
                ForEach(0..<3, id: \.self) { index in
                    let lift = lift(index, at: time)
                    Circle()
                        .frame(width: size.dot, height: size.dot)
                        .opacity(0.3 + 0.7 * lift)
                        .offset(y: -size.dot * 0.45 * lift)
                }
            }
            // Room for the rise, so the row it's in doesn't move with it.
            .padding(.vertical, size.dot * 0.45)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement()
        .accessibilityLabel("Working")
    }

    /// 0...1: how far up (and how dark) a dot is. Each follows the one before it by a beat.
    private func lift(_ index: Int, at time: TimeInterval) -> Double {
        if let progress, progress < 1 {
            // Pulled part way: this many dots are in.
            return progress * 3 > Double(index) + 0.5 ? 0.6 : 0
        }
        guard !reduceMotion else { return 0.5 }
        let period = 1.2
        let phase = (time / period - Double(index) * 0.16).truncatingRemainder(dividingBy: 1)
        // Up and down over the first half of the beat, resting for the second.
        return phase < 0.5 ? sin(phase * 2 * .pi) : 0
    }
}

extension View {
    /// `.refreshable`, shown with the app's dots instead of iOS's spinner (which the app keeps
    /// clear: see `DabbleMeApp`): they come in with the pull and keep going until the refresh
    /// is done. On the scrolling view, in `.refreshable`'s place.
    func refreshDots(_ action: @escaping @MainActor () async -> Void) -> some View { modifier(RefreshDots(action: action)) }
}

struct RefreshDots: ViewModifier {
    let action: @MainActor () async -> Void
    @State private var pull: CGFloat = 0
    /// The refresh is under way (the pull's been let go, and may have settled back).
    @State private var isRefreshing = false
    /// How far a pull goes before letting go refreshes (iOS's own distance, near enough).
    static let threshold: CGFloat = 70
    /// Where the gap opens above something else (the Journal's pills): the dots show there instead.
    @Environment(\.refreshShelf) private var shelf
    @State private var page = PulledPage()

    func body(content: Content) -> some View {
        content
            .refreshable { @MainActor in
                isRefreshing = true
                shelf?.isRefreshing = true
                await page.still()
                await action()
                isRefreshing = false
                shelf?.isRefreshing = false
            }
            .onScrollPhaseChange { _, phase in page.isMoving = phase != .idle }
            .onDisappear { page.isMoving = false }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                -(geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, overscroll in
                if shelf == nil { pull = max(0, overscroll) }
            }
            // How far under its place the page is: for the shelf, which moves with it.
            .onScrollGeometryChange(for: CGFloat.self) { -$0.contentOffset.y } action: { _, top in
                guard let shelf else { return }
                let gap = max(0, top - shelf.restTop)
                if shelf.gap != gap { shelf.gap = gap }
            }
            .overlay(alignment: .top) {
                if shelf == nil, pull > 14 || isRefreshing {
                    TypingDots(size: .regular, progress: isRefreshing ? nil : min(1, pull / Self.threshold))
                        .opacity(isRefreshing ? 1 : min(1, (pull - 14) / 24))
                        // In the middle of the gap the pull opens above the page (or, once the
                        // page has settled with the refresh still going, of the gap it's left).
                        .offset(y: max(isRefreshing ? 18 : 2, pull / 2 - 10))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .animation(.easeOut(duration: 0.2), value: isRefreshing)
    }
}

/// Whether a page is still. iOS starts a refresh while the page is still pulled, and one that adds
/// or removes a row before it has come to rest goes wrong: under the finger the page is left hanging
/// where it was held (iOS drops the bounce back), and on the way back the new row lands out of view
/// above. So the refresh waits for the page.
@MainActor
private final class PulledPage {
    var isMoving = false {
        didSet {
            guard !isMoving else { return }
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func still() async {
        guard isMoving else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
}

/// A row that stays over a page at its top (the Journal's pills): a pull to refresh opens its gap,
/// and shows its dots, above the row instead of between it and the page.
@MainActor
@Observable
final class RefreshShelf {
    /// How far down the page has been pulled (or is held, while it refreshes).
    var gap: CGFloat = 0
    var isRefreshing = false
    /// Where the page's content starts at rest, down from the top of the screen.
    @ObservationIgnored var restTop: CGFloat = 0 {
        didSet { if gap > 0 { gap = max(0, gap + oldValue - restTop) } }
    }

    /// Another page is under the row, and one that can't be pulled wouldn't say it's at rest.
    func close() {
        gap = 0
        isRefreshing = false
    }
}

extension EnvironmentValues {
    @Entry var refreshShelf: RefreshShelf?
}

/// The row itself: down with the page as it's pulled, on paper, with the dots in the gap.
/// (On its own, as the gap changes on every frame of a pull.)
struct OnRefreshShelf: ViewModifier {
    let shelf: RefreshShelf

    func body(content: Content) -> some View {
        let gap = shelf.gap
        content
            .offset(y: gap)
            .background(alignment: .top) { Color("Paper").padding(.bottom, -gap) }
            .overlay(alignment: .top) {
                if gap > 14 {
                    TypingDots(size: .regular, progress: shelf.isRefreshing ? nil : min(1, gap / RefreshDots.threshold))
                        .opacity(min(1, (gap - 14) / 24))
                        .frame(height: gap)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}
