import SwiftUI

/// Under a list that loads page by page (Photos, Songs, Search): a spinner while there's more to
/// come, or a way to try again when the next page didn't load.
struct NextPageRow: View {
    let failed: Bool
    let retry: () -> Void

    var body: some View {
        Group {
            if failed {
                VStack(spacing: 6) {
                    Text("Couldn't load more.")
                        .foregroundStyle(.secondary)
                    Button("Try Again", action: retry)
                        .buttonStyle(.borderless)
                }
                .font(.subheadline)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity)
    }
}
