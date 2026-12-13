import SwiftUI
import UIKit

extension Song {
    /// Opens the song in the Spotify app: by its link when the app takes those, else by Spotify's
    /// own spotify: address, and only without the app on Spotify's web page.
    @MainActor
    func openInSpotify() {
        let web = spotifyUrl
        let app = trackID.flatMap { URL(string: "spotify:track:\($0)") }
        UIApplication.shared.open(web, options: [.universalLinksOnly: true]) { opened in
            guard !opened else { return }
            guard let app else { UIApplication.shared.open(web); return }
            UIApplication.shared.open(app) { opened in
                if !opened { UIApplication.shared.open(web) }
            }
        }
    }
}

/// A song with its play button (stop, while it's the one playing): on the Songs list and under an
/// entry. Touch and hold opens it in Spotify.
struct SongButton: View {
    let song: Song
    let isPlaying: Bool
    let action: () -> Void
    /// When a hold last opened Spotify: the lift that ends that hold isn't a tap on Play too.
    /// Cleared on coming back to the app: Spotify opening over it cancels that lift, so the next
    /// tap is a real one.
    @State private var heldAt: Date?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Button {
            if let heldAt, Date.now.timeIntervalSince(heldAt) < 5 {
                self.heldAt = nil
                return
            }
            action()
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle.fill")
                    .font(.title2)
                    .contentTransition(.symbolEffect(.replace))
                Text(song.label)
                    .font(.subheadline.weight(isPlaying ? .semibold : .regular))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Color("AccentColor"))
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
            heldAt = .now
            song.openInSpotify()
        })
        .sensoryFeedback(.impact(weight: .medium), trigger: heldAt) { _, new in new != nil }
        .onChange(of: scenePhase) { _, phase in if phase != .active { heldAt = nil } }
        // The row's own hold (the entry's preview) leaves the song to its hold.
        .background(OwnsHold())
        .accessibilityLabel(song.label)
        .accessibilityValue(isPlaying ? "Playing" : "")
        .accessibilityHint(isPlaying ? "Stops it. Touch and hold to open in Spotify." : "Plays it. Touch and hold to open in Spotify.")
        .accessibilityAddTraits(isPlaying ? .isSelected : [])
        .accessibilityAction(named: "Open in Spotify") { song.openInSpotify() }
    }
}

/// Marks a view whose touch-and-hold is its own: the context menus of the rows and scroll views
/// around it (`entryPreview`, `entryRowMenu`, `dayPreview`) don't open over it.
struct OwnsHold: UIViewRepresentable {
    func makeUIView(context: Context) -> OwnHoldMark {
        let mark = OwnHoldMark()
        mark.isUserInteractionEnabled = false
        mark.backgroundColor = .clear
        return mark
    }

    func updateUIView(_ view: OwnHoldMark, context: Context) {}
}

final class OwnHoldMark: UIView {
    private static let marks = NSHashTable<OwnHoldMark>.weakObjects()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { Self.marks.add(self) }
    }

    /// A spot (in `host`'s coordinates) held on a view that keeps its hold for itself.
    static func covers(_ location: CGPoint, in host: UIView) -> Bool {
        guard let window = host.window else { return false }
        return marks.allObjects.contains { mark in
            mark.window === window && !mark.isHidden && mark.convert(mark.bounds, to: host).contains(location)
        }
    }
}
