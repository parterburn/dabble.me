import SwiftUI

/// An entry written on this iPhone that dabble.me doesn't have yet: its day, a few words of it,
/// and what it's waiting for. A tap opens it, to change it, sort it out or delete it.
struct UnsentRow: View {
    let item: UnsentEntry
    /// Not on Today for today's own, under its date.
    var showsDate = true
    @Environment(AppModel.self) private var model
    @AppStorage(ReadingFontStyle.storageKey) private var fontStyle = ReadingFontStyle.serif
    @State private var confirmingDelete = false
    private var unsent: UnsentEntries { .shared }

    var body: some View {
        Button { model.openUnsent(item) } label: {
            VStack(alignment: .leading, spacing: 6) {
                if showsDate, let day = item.day {
                    Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                        .font(.subheadline.weight(.semibold))
                }
                Text(item.excerpt)
                    .font(.system(.body, design: fontStyle.design)) // as entries read around it
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                StatusLine(status, systemImage: icon)
                    .foregroundStyle(item.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // Even one that can't be opened yet can be copied, or let go.
        .contextMenu {
            Button("Copy Text", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.plainText }
            if unsent.sendingID != item.id {
                Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
            }
        }
        .confirmationDialog("Delete this from your iPhone?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { model.discardUnsent(item) }
        } message: {
            Text(item.mayHaveArrived ? "It may already be on Dabble Me. If so, it stays there." : "It isn't saved to Dabble Me yet, so this can't be undone.")
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the entry")
        .accessibilityIdentifier("UnsentEntry")
    }

    private var status: String {
        if let problem = item.problem { return problem }
        if unsent.sendingID == item.id { return "Saving to Dabble Me…" }
        return unsent.isOnline ? "On this iPhone for now. Waiting to save to Dabble Me." : "On this iPhone for now. It'll save to Dabble Me when you're back online."
    }

    private var icon: String {
        if item.problem != nil { return "exclamationmark.circle" }
        return unsent.sendingID == item.id ? "arrow.up.circle" : "iphone"
    }
}

/// A small line with its icon close beside it. (A `Label` in a list sets its icon in a wide
/// column of its own, as Settings' rows have, which pushes a line like this out of place.)
struct StatusLine: View {
    let text: String
    let systemImage: String

    init(_ text: String, systemImage: String) {
        self.text = text
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage).accessibilityHidden(true)
            Text(text).multilineTextAlignment(.leading)
        }
        .font(.footnote)
    }
}

/// An unsent entry opened to change (with the entry on dabble.me, when it's an edit of one).
struct OpenedUnsent: Identifiable {
    let item: UnsentEntry
    let entry: EntryDetail?
    var id: UUID { item.id }
}

/// The composer for an unsent entry, over whatever tab's showing, and the short notices about saving.
struct UnsentEntrySheets: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .sheet(item: $model.openedUnsent) { opened in
                ComposeView(mode: opened.entry.map(ComposeView.Mode.edit) ?? .new, unsent: opened.item)
            }
            .overlay(alignment: .top) {
                if let notice = model.notice {
                    Text(notice)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.regularMaterial, in: .rect(cornerRadius: 20))
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .transition(.opacity)
                        .onTapGesture { model.notice = nil }
                        .accessibilityIdentifier("SaveNotice")
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.notice)
            .task(id: model.notice) {
                guard let notice = model.notice else { return }
                AccessibilityNotification.Announcement(notice).post()
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { model.notice = nil }
            }
    }
}
