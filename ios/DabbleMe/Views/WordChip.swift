import SwiftUI

/// A word in a tinted capsule, as Past Entry Filters and Custom Vocabulary list them. With
/// `remove`, it carries its own × to take the word out; without, it's a fixed one (a hashtag
/// dictation picked up on its own), drawn quieter so the two read apart.
struct WordChip: View {
    let word: String
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Text(word)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(remove == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .lineLimit(1)
            if let remove {
                Button(action: remove) {
                    appIcon("slab-close")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 10, height: 10)
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove \(word)")
            }
        }
        // Both kinds the height of the × button, so a row of them lines up.
        .frame(minHeight: 22)
        .padding(.leading, 12)
        .padding(.trailing, remove == nil ? 12 : 4)
        .padding(.vertical, 3)
        .background(Capsule().fill(remove == nil ? Color.primary.opacity(0.07) : Color.accentColor.opacity(0.12)))
        .accessibilityElement(children: remove == nil ? .combine : .contain)
    }
}
