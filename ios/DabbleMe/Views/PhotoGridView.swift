import SwiftUI

/// Journal > Photos: every entry with a photo, newest first, by year, on paper as on the web. Tap
/// one to open that day; the Journal's scrubber on the right edge goes to a month.
struct PhotoGridView: View {
    /// Opens an entry (a tap, or long-press → Open).
    var open: (EntryRoute) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// What's loaded lives in the model (`AppModel.photoPages`), so it's there again when the
    /// view comes back.
    private var pages: PagedEntries { model.photoPages }
    private var entries: [EntrySummary] { pages.entries }
    private var nextPage: Int? { pages.nextPage }
    private var isLoading: Bool { pages.isLoading }
    private var error: String? { pages.error }
    /// Within a screen of the end of what's loaded.
    @State private var nearEnd = false
    @State private var photoHeight: CGFloat = 0
    /// A year's heading: taller at larger text sizes.
    @State private var headerHeight = MonthHeader.bandHeight

    var body: some View {
        Group {
            if entries.isEmpty {
                if let error {
                    ContentUnavailableView {
                        Label("Couldn't load your photos", icon: "slab-images")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try Again") { Task { await reload() } }
                    }
                } else if isLoading || nextPage != nil {
                    ProgressView()
                } else {
                    ContentUnavailableView {
                        Label("No photos yet", icon: "slab-images")
                    } description: {
                        Text("Entries with photos will show up here.")
                    }
                }
            } else {
                ScrollViewReader { proxy in
                ScrollView {
                    // Not a lazy stack: each year's heading has to be there to stay at the top
                    // while its photos go by. The photos themselves are lazy.
                    VStack(spacing: 0) {
                        ForEach(PhotoYear.group(entries)) { year in
                            PhotoYearSection(year: year.year, count: pages.yearCounts[year.year], headerHeight: $headerHeight) { grid(year.entries) }
                        }
                        if nextPage != nil {
                            NextPageRow(failed: error != nil && !isLoading) { Task { await load(reset: false) } }
                                .padding()
                        }
                    }
                }
                // The next page, by where the scroll is. Not as the last photo appears: after a reload
                // from the top that photo may be there already, and nothing would ask for more.
                .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY > $0.contentSize.height - $0.containerSize.height } action: { _, near in
                    nearEnd = near
                }
                .onChange(of: nearEnd && nextPage != nil && !isLoading && error == nil, initial: true) { _, wanted in
                    if wanted { Task { await load(reset: false) } }
                }
                // The Journal's scrubber: drag to a month, tap for the calendar.
                .entriesScrubber(entries, proxy: proxy, headerHeight: headerHeight, rowHeight: photoHeight)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .paperPage()
        .refreshDots { await reload() }
        // The first time, a spinner until the first page is in; after that, what's loaded shows
        // at once, and loads again from the top only if entries changed since (shown meanwhile).
        .task { if entries.isEmpty || pages.stale { await reload() } }
        // A photo that was still processing is ready: its square shows it.
        .onChange(of: model.photosFinished) { Task { await refreshNewest() } }
    }

    /// As many as fit: small on a phone, larger on an iPad. iPhone Duo open is as wide as an iPad,
    /// but its list has only half of that: three across, as when it's closed.
    private var columns: [GridItem] {
        guard sizeClass == .regular else { return [GridItem(.adaptive(minimum: 110), spacing: 8)] }
        guard UIDevice.current.userInterfaceIdiom == .phone else { return [GridItem(.adaptive(minimum: 200), spacing: 8)] }
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
    }

    private func grid(_ entries: [EntrySummary]) -> some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(entries) { entry in
                // Through `open`, so on a wide screen the day opens beside the grid.
                Button { open(EntryRoute(id: entry.id)) } label: {
                    PhotoCell(entry: entry)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { photoHeight = $0 }
                .buttonStyle(.plain)
                .entryPreview(entry) { open(EntryRoute(id: entry.id)) }
            }
        }
        .padding(.horizontal, 12)
    }

    /// From the top, with the years' counts. The photos don't wait for those: a year shows without
    /// its count until it's known.
    private func reload() async {
        let counts = Task { await loadCounts() }
        await load(reset: true)
        await counts.value
    }

    private func loadCounts() async {
        let pages = self.pages // this account's, held through the request (see `load`)
        if let counts = try? await model.photoYearCounts() { pages.yearCounts = counts }
    }

    /// The newest page again, laid over what's loaded (a photo just finished is among the
    /// latest), so someone far down the grid keeps their place and the pages under it.
    private func refreshNewest() async {
        let pages = self.pages // this account's, held through the request (see `load`)
        guard !pages.entries.isEmpty, let result = try? await model.photoEntries(page: 1) else { return }
        let fresh = Dictionary(result.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(pages.entries.map(\.id))
        pages.entries = result.entries.filter { !known.contains($0.id) } + pages.entries.map { fresh[$0.id] ?? $0 }
        await loadCounts()
    }

    private func load(reset: Bool) async {
        // This account's list, held through the request: if they sign out meanwhile, the reply
        // lands in a list no one shows.
        let pages = self.pages
        let page = reset ? 1 : pages.nextPage
        guard let page, !pages.isLoading || reset else { return }
        pages.isLoading = true
        defer { pages.isLoading = false }
        // Marked stale again while this loads (another edit), it stays stale.
        if reset { pages.stale = false }
        do {
            let result = try await model.photoEntries(page: page)
            pages.entries = reset ? result.entries : pages.entries + result.entries.filter { new in !pages.entries.contains { $0.id == new.id } }
            pages.nextPage = result.nextPage
            pages.error = nil
        } catch is CancellationError {
            if reset { pages.stale = true }
        } catch {
            pages.error = error.localizedDescription
            if reset {
                // Still to load: tried again next time it shows. Nothing showing yet: the error
                // shows (no spinner); otherwise what's there stays, with its pages under it.
                pages.stale = true
                if pages.entries.isEmpty { pages.nextPage = nil }
            }
        }
    }
}

/// A year's run of photos, newest first.
struct PhotoYear: Identifiable, Equatable {
    let year: Int
    var entries: [EntrySummary]
    var id: Int { year }

    /// The entries by year, in the order they come (newest first, as they load).
    static func group(_ entries: [EntrySummary]) -> [PhotoYear] {
        var years: [PhotoYear] = []
        for entry in entries {
            if let place = years.firstIndex(where: { $0.year == entry.year }) {
                years[place].entries.append(entry)
            } else {
                years.append(PhotoYear(year: entry.year, entries: [entry]))
            }
        }
        return years
    }
}

/// A year's photos under its heading, which stays right under the Journal's views (or the clock,
/// while they're away) as the photos go by, then leaves with the last of them. By hand: a scroll
/// view's own pinned headers stop where the views end, showing or not.
private struct PhotoYearSection<Photos: View>: View {
    let year: Int
    let count: Int?
    /// Measured here, and the same for every year.
    @Binding var headerHeight: CGFloat
    @ViewBuilder let photos: Photos
    @Environment(\.journalBars) private var bars

    var body: some View {
        let pin = bars.map { $0.pillsBottom - $0.lift } ?? 0
        let headerHeight = self.headerHeight
        VStack(spacing: 0) {
            header.hidden() // its room
            photos.padding(.bottom, 14)
        }
        .overlay(alignment: .top) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { self.headerHeight = $0 }
                .frame(maxHeight: .infinity, alignment: .top)
                .visualEffect { content, proxy in
                    let section = proxy.frame(in: .global)
                    return content.offset(y: min(max(pin - section.minY, 0), max(section.height - headerHeight, 0)))
                }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(year))
                .font(.headline)
                .foregroundStyle(.tint)
            if let count {
                Text(count == 1 ? "1 photo" : "\(count.formatted()) photos")
                    .font(.subheadline)
                    .foregroundStyle(.listNote)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12) // in line with the photos, and the Journal's views over them
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A little of it up under the Journal's views: as they slide, the two can land a fraction of a
        // point apart, and the photos showed through as a hairline.
        .background { Color("Paper").padding(.top, -2) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("PhotoYear-\(String(year))")
    }
}

/// A square photo with its date over a dark fade, as on the web (`.s-photo-grid__photo`).
private struct PhotoCell: View {
    let entry: EntrySummary

    private static let shape = RoundedRectangle(cornerRadius: 8)

    /// Dark enough at the bottom for the date to read on snow, white shirts and busy collages.
    private static let fade = LinearGradient(stops: [.init(color: .black.opacity(0.7), location: 0),
                                                     .init(color: .black.opacity(0.5), location: 0.45),
                                                     .init(color: .black.opacity(0.15), location: 0.78),
                                                     .init(color: .clear, location: 1)],
                                             startPoint: .bottom, endPoint: .top)

    var body: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if entry.imageProcessing {
                    ProgressView()
                } else if let url = entry.thumbnailURL(width: 400) {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: appIcon("slab-image").foregroundStyle(.secondary)
                        default: EmptyView()
                        }
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(entry.day?.formatted(.dateTime.month(.abbreviated).day().year()) ?? "")
                    .font(.footnote.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6) // the year still fits at large text sizes
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 1.5)
                    .padding(EdgeInsets(top: 28, leading: 8, bottom: 6, trailing: 8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Self.fade)
            }
            .clipShape(Self.shape)
            .overlay(Self.shape.strokeBorder(Color.primary.opacity(0.08)))
            .contentShape(Self.shape)
            .accessibilityElement()
            .accessibilityLabel("Photo from \(entry.day?.long ?? entry.date)")
            .accessibilityAddTraits(.isButton)
    }
}

extension EntrySummary {
    var year: Int { Int(date.prefix(4)) ?? 0 }

    /// A smaller copy of the photo through Cloudflare image resizing when the URL supports it
    /// (production photos are served via /cdn-cgi/image/), else the original.
    func thumbnailURL(width: Int, height: Int? = nil) -> URL? {
        Self.thumbnailURL(imageUrl, width: width, height: height)
    }

    /// The stand-in picture an entry has while its photo uploads ("Images Uploading"): fine on
    /// a page that will load the real one, not for a widget or a notification, which keep it.
    static func isUploadingPlaceholder(_ imageUrl: String?) -> Bool {
        imageUrl?.hasSuffix("/uploading.png") == true
    }

    /// With a height too, the server crops to that shape (a square thumbnail).
    static func thumbnailURL(_ imageUrl: String?, width: Int, height: Int? = nil) -> URL? {
        guard let imageUrl else { return nil }
        // Whatever options the address came with (the server's are "quality=100"), as the web does.
        let resized = imageUrl.replacingOccurrences(of: #"/cdn-cgi/image/[^/]+/"#,
                                                    with: "/cdn-cgi/image/width=\(width),\(height.map { "height=\($0)," } ?? "")quality=85,fit=cover/",
                                                    options: .regularExpression)
        return URL(string: resized)
    }

    #if DEBUG
    /// Screenshots and UI tests without stored photos: two entries in three with a stand-in photo
    /// the development server has on hand, the rest as they are.
    var withStandInPhoto: EntrySummary {
        let standIns = ["baby", "runner", "first-date", "anxious", "untamed", "monkey-wrench", "caste", "born-a-crime", "second-mountain"]
        guard imageUrl == nil, id % 3 != 0 else { return self }
        return EntrySummary(id: id, date: date, excerpt: excerpt,
                            imageUrl: AppConfig.webURL("assets/\(standIns[id % standIns.count]).jpg").absoluteString, imageProcessing: false,
                            hashtags: hashtags, updatedAt: updatedAt, previewText: previewText,
                            yearsAgo: yearsAgo, datedHashtags: datedHashtags, songs: songs,
                            previewTruncated: previewTruncated, wordCount: wordCount)
    }
    #endif
}
