import SwiftUI

/// A timeline/search/On This Day row, laid out like a post in a feed: the date in its own column
/// on the left, a long preview, then the photo large below it. A preview that's cut off says
/// "Show more" and a tap anywhere expands it in place; otherwise (or once expanded) a tap opens the
/// entry. While you read a long expanded entry, its date floats down alongside it. Swipe left for
/// Actions (Reflect, Edit, Delete and the entry's tags).
struct TimelineEntryRow: View {
    let entry: EntrySummary
    var showsYear = false
    /// The weekday and day in a column at the left. Not for Today's Entry, under its own date.
    var showsDate = true
    let isExpanded: Bool
    let actions: EntryActions
    let onExpand: () -> Void
    let onOpen: () -> Void

    @Environment(AppModel.self) private var model
    /// Beside the entry pane (a wide screen): a shorter preview and a small photo at its side, as
    /// the entry itself is open on the right at full size.
    @Environment(\.compactTimelineRows) private var compact
    @State private var full: EntryDetail?
    @State private var previewHeight: CGFloat = 0
    @State private var fullPreviewHeight: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    @AppStorage(ReadingTextSize.storageKey) private var textSize = ReadingTextSize.standard
    @AppStorage(ReadingFontStyle.storageKey) private var fontStyle = ReadingFontStyle.serif

    /// Lines of preview before "Show more" (fewer beside the entry pane).
    private static let previewLines = 7
    private static let compactPreviewLines = 4
    private var previewLineLimit: Int { compact ? Self.compactPreviewLines : Self.previewLines }
    private var hasPhoto: Bool { entry.imageProcessing || entry.imageURL != nil }
    private static let avatarColumn: CGFloat = 42
    private static let gutter: CGFloat = 14

    private var bodyFont: Font { .system(size: bodySize * textSize.scale, design: fontStyle.design) }
    /// The room between a paragraph's lines: the entry page's (and the editor's).
    private var lineSpacing: CGFloat { 5 * textSize.scale }
    private var previewText: String { entry.previewText ?? entry.excerpt }

    /// Collapsed and expanded are the same text, set the same way: expanding only lifts the line
    /// limit (and swaps in the full text when the server's preview was cut short), so nothing
    /// shifts. Light Markdown; list lines ("- item") show as bullets, a divider as dashes. Web addresses are links
    /// either way (a tap on one opens it; anywhere else expands or opens the entry). #hashtags are
    /// tinted, and links once expanded.
    private var source: String {
        let source = isExpanded ? (full?.bodyText ?? previewText) : previewText
        // Dated #tags and Spotify links at the entry's end show again under it (pills, the songs),
        // so not here as well (when this is the whole entry: a cut preview doesn't reach its end).
        guard !previewIsCut || (isExpanded && full != nil) else { return source }
        return RichText.droppingTrailing(hashtags: (entry.datedHashtags ?? []).map(\.tag),
                                         songLinks: entry.songs?.isEmpty == false, from: source)
    }

    /// Words to show. An entry that's only a photo shows just the photo where it's large (Today,
    /// the Journal), with no line over it. Beside a small photo (a compact row) "📷 Photo" stays,
    /// standing in for the preview.
    private var hasWords: Bool { !source.isEmpty || !hasPhoto || compact }

    private var styledText: AttributedString {
        let source = source
        if source.isEmpty { return AttributedString("📷 Photo") }
        let text = Self.tighteningParagraphGaps(in: AttributedString.journal(RichText.previewLines(source)),
                                                fontSize: bodySize * textSize.scale, lineSpacing: lineSpacing,
                                                design: fontStyle.design, uiDesign: fontStyle.uiDesign)
        return RichText.linkingURLs(in: RichText.readingHashtags(in: text, font: bodyFont, linked: isExpanded))
    }

    /// Paragraphs come with a blank line between them, a whole line tall; the entry page spaces
    /// them with paragraph spacing instead (0.6 of the text size, `RichText.applyListIndents`).
    /// Each blank line is set in a font small enough that it, with the line spacing under it,
    /// comes to that same gap.
    private static func tighteningParagraphGaps(in text: AttributedString, fontSize: CGFloat, lineSpacing: CGFloat,
                                                design: Font.Design, uiDesign: UIFontDescriptor.SystemDesign) -> AttributedString {
        let gapFont = Font.system(size: paragraphGapFontSize(fontSize: fontSize, lineSpacing: lineSpacing, design: uiDesign), design: design)
        var result = text
        let characters = Array(result.characters)
        var index = result.startIndex
        for offset in characters.indices {
            let next = result.index(afterCharacter: index)
            if offset > 0, characters[offset] == "\n", characters[offset - 1] == "\n" {
                result[index..<next].font = gapFont
            }
            index = next
        }
        return result
    }

    /// The size of font whose line, plus `lineSpacing`, is the entry page's paragraph spacing at
    /// `fontSize`. (At least 1pt: a gap can't be less than no line at all.)
    static func paragraphGapFontSize(fontSize: CGFloat, lineSpacing: CGFloat, design: UIFontDescriptor.SystemDesign = .serif) -> CGFloat {
        let gap = (fontSize * 0.6).rounded() - lineSpacing
        let base = UIFont.systemFont(ofSize: 100)
        let font = base.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: 100) } ?? base
        return max(gap / (font.lineHeight / 100), 1)
    }

    private var showsSongs: Bool { entry.songs?.isEmpty == false && (isExpanded || !isTruncated) }
    private var hasDatedTags: Bool { entry.datedHashtags?.isEmpty == false }
    private var gapBelowWriting: CGFloat {
        EntryPhoto.gapBelowWriting(fontSize: bodySize * textSize.scale, lineSpacing: lineSpacing, design: fontStyle.uiDesign)
    }

    /// The server's preview stops at about 1,500 characters; past that, expanding loads the rest.
    private var previewIsCut: Bool {
        // The server says; an older one didn't, but its cut previews end in "...".
        entry.previewTruncated ?? (entry.previewText?.hasSuffix("...") ?? false)
    }

    /// More to read than the preview shows: cut off on screen, or longer than the server's preview.
    private var isTruncated: Bool {
        fullPreviewHeight > previewHeight + 1 || previewIsCut
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsYear, let year = entry.day?.year {
                // Search and On This Day: "1 year ago · 2025".
                Text(entry.yearsAgo.map { "\($0 == 1 ? "1 year" : "\($0) years") ago · \(year)" } ?? year)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
            }
            if compact, hasPhoto {
                // The photo small, beside the writing (the open entry shows it large).
                HStack(alignment: .top, spacing: 12) {
                    entryText
                    smallPhoto
                }
            } else if hasWords {
                entryText
            }
            // Songs once the whole entry shows (expanded, or short enough not to need it).
            if showsSongs, let songs = entry.songs {
                SongList(songs: songs)
            }
            // Only dated #tags get a line of their own (their age), just above the photo.
            if hasDatedTags, let dated = entry.datedHashtags {
                DatedHashtagRow(hashtags: dated)
            }
            if hasPhoto, !compact {
                EntryPhoto(url: entry.thumbnailURL(width: 1000), isProcessing: entry.imageProcessing, day: entry.day)
                    .frame(maxWidth: .infinity, maxHeight: 320, alignment: .leading)
                    // As tall as the photo is at this width (up to that limit), and no taller.
                    .fixedSize(horizontal: false, vertical: true)
                    .clipShape(.rect(cornerRadius: 12))
                    // Right under the writing, as far below it as its paragraphs are apart
                    // (the stack's own gap is already there).
                    .padding(.top, showsSongs || hasDatedTags || !hasWords ? 0 : max(gapBelowWriting - 10, 0))
            }
        }
        // At least as tall as the date beside it, so a one-line entry doesn't crowd the divider.
        .frame(maxWidth: .infinity, minHeight: showsDate ? 56 : nil, alignment: .topLeading)
        .padding(.leading, showsDate ? Self.avatarColumn + Self.gutter : 0)
        .overlay(alignment: .topLeading) { if showsDate { FloatingDate(day: entry.day, width: Self.avatarColumn) } }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .onTapGesture {
            // A tap on the swiped-open Actions button can reach the row under it too: a turn
            // later, so that button's had its say, and not when it was the one tapped.
            DispatchQueue.main.async {
                guard !actions.wasJustSwiped(entry.id) else { return }
                if !isExpanded, isTruncated { onExpand() } else { onOpen() }
            }
        }
        // Reload the full entry whenever its summary changes (an edit, or a refresh that brought
        // new text from the web or email), not just the first time it's expanded.
        // Only when the server's preview was cut short: otherwise the preview is the whole entry.
        .task(id: "\(isExpanded)|\(entry.updatedAt)") {
            guard isExpanded, previewIsCut else { return }
            if full?.updatedAt != entry.updatedAt { full = try? await model.entry(id: entry.id) }
        }
        // Swipe left for Actions (a tap opens).
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                actions.swiped(entry.id)
                Task { await actions.showActions(for: entry.id, model: model) }
            } label: {
                Label("Actions", icon: "slab-bolt")
            }
            .tint(.gray)
        }
        // Collapsed it reads as one; expanded, its #tag pills are buttons of their own.
        .accessibilityElement(children: isExpanded ? .contain : .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(!isExpanded && isTruncated ? "Shows the whole entry" : "Opens the entry")
    }

    /// One `Text` either way, with "Show more" when there's more. The full height is measured
    /// behind it to tell.
    private var entryText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(styledText)
                .font(bodyFont)
                .lineSpacing(lineSpacing)
                .lineLimit(isExpanded ? nil : previewLineLimit)
                // Its own height, whole or cut to the preview's lines, whatever the row offers: left
                // to give way, a collapsed preview lost lines to the photo under it (which took the
                // room and sat in the middle of it), and an expanded one kept the collapsed height.
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { previewHeight = $0 }
                .background(alignment: .topLeading) {
                    if !isExpanded {
                        Text(styledText)
                            .font(bodyFont)
                            .lineSpacing(lineSpacing)
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .onGeometryChange(for: CGFloat.self, of: \.size.height) { fullPreviewHeight = $0 }
                    }
                }
            if !isExpanded, isTruncated {
                Text("Show more")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
            }
        }
    }

    /// The photo as a small square, for a row beside the entry pane.
    @ViewBuilder
    private var smallPhoto: some View {
        if let url = entry.thumbnailURL(width: 200), !entry.imageProcessing {
            EntryThumbnail(url: url)
        } else {
            EntryPhoto(url: nil, isProcessing: true, size: .thumbnail)
        }
    }
}

/// "THU / 7" on a paper badge in the left column. In a row taller than the screen it stays just
/// below the sticky month header while the row scrolls by, then leaves with it. (On its own: the
/// header moves with the Journal's pills, and only the dates need to know.)
private struct FloatingDate: View {
    let day: JournalDay?
    let width: CGFloat
    @Environment(\.timelinePinTop) private var pinTop
    @Environment(\.journalBars) private var bars

    var body: some View {
        let pin = bars.map { $0.pillsBottom - $0.lift + MonthHeader.bandHeight } ?? pinTop
        let height: CGFloat = 52
        return DayBadge(day: day, width: width, height: height)
            .frame(maxHeight: .infinity, alignment: .top)
            .visualEffect { content, proxy in
                let frame = proxy.frame(in: .scrollView)
                let travel = max(frame.height - height - 8, 0)
                // Pinned a little below the month header, clear of its border.
                return content.offset(y: min(max(pin + 10 - frame.minY, 0), travel))
            }
            .accessibilityHidden(true)
    }
}

/// A day's weekday over its number ("THU / 7") on a rounded paper badge, like an avatar at the
/// head of a post: the left column of the Journal, Search, On This Day and Songs rows.
struct DayBadge: View {
    let day: JournalDay?
    var numberFont: Font = .title2.weight(.semibold)
    var width: CGFloat = 42
    var height: CGFloat = 52

    var body: some View {
        VStack(spacing: 0) {
            Text(day?.weekdayShort.uppercased() ?? "")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(day?.dayNumber ?? "")
                .font(numberFont)
                .monospacedDigit()
        }
        .padding(.top, 6)
        // Taller with very large text, rather than the number spilling out of the badge. (A fixed
        // width and a minimum height can't go in one frame call.)
        .frame(width: width)
        .frame(minHeight: height, alignment: .top)
        .background(Color("Paper"), in: .rect(cornerRadius: 11))
    }
}

extension View {
    /// A timeline row in a list: close to the screen edges, with separators running edge to edge.
    func timelineRowLayout() -> some View {
        let side: CGFloat = 12
        return listRowInsets(EdgeInsets(top: 8, leading: side, bottom: 8, trailing: side))
            .alignmentGuide(.listRowSeparatorLeading) { _ in -side }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width + side }
    }
}

extension EnvironmentValues {
    /// Timeline rows beside the entry pane: shorter, with the photo small at the side.
    @Entry var compactTimelineRows = false
    /// Where a long expanded row's date stops as it scrolls up: the bottom of the list's sticky
    /// header, in the scroll view's coordinates.
    @Entry var timelinePinTop: CGFloat = 0
}

extension View {
    /// Lets the rows in this list float their dates just under its sticky section headers.
    func timelinePinsDates(headerHeight: CGFloat = 34) -> some View {
        modifier(TimelinePinsDates(headerHeight: headerHeight))
    }
}

private struct TimelinePinsDates: ViewModifier {
    let headerHeight: CGFloat
    @State private var top: CGFloat = 0
    @State private var settling: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, inset in
                // Every row's date reads this, so not on each frame of a change: once it's done.
                settling?.cancel()
                guard top > 0 else { top = inset; return }
                settling = Task {
                    try? await Task.sleep(for: .milliseconds(120))
                    if !Task.isCancelled { top = inset }
                }
            }
            .environment(\.timelinePinTop, top + headerHeight)
    }
}

/// Reflect/Edit from a row's swipe actions: loads the entry, then shows the reflection or the editor.
@MainActor
@Observable
final class EntryActions {
    var editing: EntryDetail?
    var reflection: EntryReflection?
    /// The Actions sheet (swipe left → Actions).
    var sheet: EntryDetail?
    /// What was chosen in it, done once it has finished closing: a sheet shown while another is
    /// still going down can come up laid out wrong (Reflection's X off its circle, no reply field).
    var afterSheet: (() -> Void)?
    var isWorking = false
    var error: String?
    /// The row whose Actions button was just tapped, and when (see `wasJustSwiped`).
    @ObservationIgnored private var swipe: (id: Int, at: ContinuousClock.Instant)?

    func swiped(_ id: Int) { swipe = (id, .now) }

    /// Its Actions button was tapped a moment ago: a tap the row also got isn't an Open.
    func wasJustSwiped(_ id: Int) -> Bool {
        guard let swipe, swipe.id == id else { return false }
        return ContinuousClock.now - swipe.at < .milliseconds(600)
    }

    func showActions(for id: Int, model: AppModel) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            sheet = try await model.entry(id: id)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Edits in the app when it can represent the entry's formatting; otherwise on dabble.me.
    func edit(_ id: Int, model: AppModel) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let entry = try await model.entry(id: id)
            if entry.document != nil { editing = entry } else { await UIApplication.shared.open(entry.webEditURL) }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    func delete(_ entry: EntryDetail, model: AppModel) async {
        do {
            try await model.deleteEntry(id: entry.id)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The reflection's sheet opens right away, reflecting inside it, so you can see where it'll appear.
    func reflect(on id: Int, model: AppModel) async {
        guard !isWorking, reflection == nil else { return }
        let pending = EntryReflection(date: "")
        reflection = pending
        do {
            let entry = try await model.entry(id: id)
            if reflection?.id == pending.id {
                reflection?.date = model.dateLine(for: entry.day, fallback: entry.date)
                reflection?.entryText = entry.bodyText
                reflection?.entryID = entry.id
                reflection?.document = entry.document
                reflection?.bodyVersion = entry.bodyVersion
            }
            await reflect(entry, pending: pending, model: model)
        } catch {
            if reflection?.id == pending.id { reflection = nil }
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
    }

    /// From Actions, which already has the entry: the sheet opens with all of it (its date, and
    /// the text the reply field needs), nothing to fill in later.
    func reflect(on entry: EntryDetail, model: AppModel) async {
        guard !isWorking, reflection == nil else { return }
        let pending = EntryReflection(date: model.dateLine(for: entry.day, fallback: entry.date), entryText: entry.bodyText,
                                      entryID: entry.id, document: entry.document, bodyVersion: entry.bodyVersion)
        reflection = pending
        await reflect(entry, pending: pending, model: model)
    }

    private func reflect(_ entry: EntryDetail, pending: EntryReflection, model: AppModel) async {
        do {
            let text = try await model.reflection(on: entry).text
            if reflection?.id == pending.id { reflection?.text = text }
        } catch {
            if reflection?.id == pending.id { reflection = nil }
            if !(error is CancellationError) { self.error = error.localizedDescription }
        }
    }
}

extension View {
    /// `open`: how this list opens an entry in full (the Actions sheet's Open).
    func entryActionSheets(_ actions: EntryActions, open: @escaping (Int) -> Void) -> some View {
        modifier(EntryActionSheets(actions: actions, open: open))
    }
}

private struct EntryActionSheets: ViewModifier {
    @Bindable var actions: EntryActions
    let open: (Int) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content
            .sheet(item: $actions.editing) { entry in
                ComposeView(mode: .edit(entry))
            }
            .sheet(item: $actions.reflection) { reflection in
                ReflectionSheet(reflection: reflection)
            }
            .sheet(item: $actions.sheet, onDismiss: {
                let next = actions.afterSheet
                actions.afterSheet = nil
                next?()
            }) { entry in
                EntryActionsSheet(entry: entry, canOpen: true,
                                  canReflect: JournalIntelligence.isEnabled(for: model.me) && entry.hasWordsToReflectOn,
                                  canEdit: model.me?.canEdit == true,
                                  canDelete: model.me?.mayDelete == true) { action in
                    actions.afterSheet = {
                        switch action {
                        case .open: open(entry.id)
                        case .reflect: Task { await actions.reflect(on: entry, model: model) }
                        case .edit: if entry.document != nil { actions.editing = entry } else { openURL(entry.webEditURL) }
                        case .delete: Task { await actions.delete(entry, model: model) }
                        case .web: openURL(entry.webUrl)
                        case .search(let tag): if let url = URL(string: "\(RichText.hashtagScheme):\(tag)") { openURL(url) }
                        }
                    }
                    actions.sheet = nil
                }
            }
            .overlay {
                if actions.isWorking {
                    ProgressView()
                        .padding(20)
                        .background(.regularMaterial, in: .rect(cornerRadius: 14))
                }
            }
            .alert("Something went wrong", isPresented: .present($actions.error)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actions.error ?? "")
            }
    }
}

/// An entry's Spotify songs: in previews, drawers and expanded rows, each a link to it. On the
/// entry itself (given `select`), each has the Songs list's play button: a tap puts the song in
/// the player under it (stop, and in bold, while it's there), and another tap stops it.
struct SongList: View {
    let songs: [Song]
    var selected: Song?
    var select: ((Song) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(songs, id: \.self) { song in
                if let select {
                    // Play and stop, as on the Songs list (tapping plays it here, so no music
                    // note); touch and hold opens it in Spotify.
                    SongButton(song: song, isPlaying: song == selected) { select(song) }
                } else {
                    Link(destination: song.spotifyUrl) { row(song, isSelected: false) }
                        .accessibilityLabel(song.label)
                        .accessibilityHint("Opens in Spotify")
                }
            }
        }
        .font(.subheadline)
        // The green of links and #hashtags in the text, and a little room below the text.
        .foregroundStyle(Color("AccentColor"))
        .padding(.top, 6)
    }

    private func row(_ song: Song, isSelected: Bool) -> some View {
        // The icon close to the song (a Label leaves more room between them).
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            appIcon("slab-music")
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            Text(song.label)
                .fontWeight(isSelected ? .semibold : .regular)
                .multilineTextAlignment(.leading)
        }
    }
}
