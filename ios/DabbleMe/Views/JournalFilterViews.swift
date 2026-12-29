import SwiftUI

/// What a month's name opens: All Entries, the years, and the months of the one that's chosen, each
/// with how many entries it has (`JournalFilter.choices`).
struct JournalFilterList: View {
    let choices: [JournalFilter.Choice]
    let chosen: JournalFilter?
    let width: CGFloat
    let maxHeight: CGFloat
    let pick: (JournalFilter?) -> Void
    /// Taller with larger text.
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 44

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(choices) { row($0).id($0.id) }
                }
                .padding(.vertical, 6)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onAppear { if let chosen { proxy.scrollTo(Optional(chosen), anchor: .center) } }
        }
        .frame(width: width, height: height)
    }

    /// All of it, or as much as there's room for, ending halfway down a row: there's more.
    private var height: CGFloat {
        let row = max(rowHeight, 44)
        let all = CGFloat(choices.count) * row + 12
        return all <= maxHeight ? all : (((maxHeight - 6) / row - 0.5).rounded(.down) + 0.5) * row + 6
    }

    private func row(_ choice: JournalFilter.Choice) -> some View {
        let isChosen = choice.filter == chosen
        return Button { pick(choice.filter) } label: {
            HStack(spacing: 8) {
                appIcon("slab-check")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
                    .foregroundStyle(.tint)
                    .opacity(isChosen ? 1 : 0)
                Text(choice.name)
                    .fontWeight(choice.isMonth ? .regular : .semibold)
                    .foregroundStyle(.primary)
                    .padding(.leading, choice.isMonth ? 16 : 0)
                Spacer(minLength: 8)
                Text(choice.count.formatted())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minHeight: max(rowHeight, 44))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(choice.name), \(choice.count) \(choice.count == 1 ? "entry" : "entries")")
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("JournalFilter-\(choice.filter?.title ?? "All")")
    }
}

/// "2024 ×" at the right of the month's band under the pills: tapped, every entry's back. It stays
/// put while the months pass under it, and goes up with them when the pills are away.
struct JournalFilterChip: View {
    let filter: JournalFilter
    let bars: JournalBars
    let shelf: RefreshShelf
    /// In from the screen's edge, as the rows are.
    static let side: CGFloat = 12
    let clear: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var nameHeight: CGFloat = 18

    var body: some View {
        Button(action: clear) {
            HStack(spacing: 5) {
                Text(filter.shortTitle).font(.footnote.weight(.semibold)).monospacedDigit()
                Image(systemName: "xmark").font(.caption2.weight(.bold))
            }
            .foregroundStyle(.tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 27)
            .background(.tint.opacity(0.14), in: .capsule)
            .padding(.horizontal, Self.side)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Showing \(filter.title), clear filter")
        .accessibilityIdentifier("JournalFilterChip")
        // Centered on the band (its name's line and 10pt over and under it), a little shorter than
        // a finger's 44pt.
        .offset(y: (nameHeight + 20 - 44) / 2)
        // Down with a pull to refresh, as the band is, and up with the pills.
        .offset(y: bars.pillsHeight + shelf.gap - bars.lift)
    }
}
