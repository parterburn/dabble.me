import SwiftUI

/// Journal > Photos: every entry with a photo, newest first. Tap one to open that day; the
/// Journal's scrubber on the right edge goes to a month.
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

    var body: some View {
        Group {
            if entries.isEmpty {
                if let error {
                    ContentUnavailableView {
                        Label("Couldn't load your photos", icon: "slab-images")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try Again") { Task { await load(reset: true) } }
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
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: sizeClass == .regular ? 210 : 110), spacing: 8)], spacing: 8) {
                        ForEach(entries) { entry in
                            // Through `open`, so on a wide screen the day opens beside the grid.
                            Button { open(EntryRoute(id: entry.id)) } label: {
                                PhotoCell(entry: entry)
                            }
                            .buttonStyle(.plain)
                            .entryPreview(entry) { open(EntryRoute(id: entry.id)) }
                            .task {
                                if entry.id == entries.last?.id { await load(reset: false) }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    if nextPage != nil {
                        NextPageRow(failed: error != nil && !isLoading) { Task { await load(reset: false) } }
                            .padding()
                    }
                }
                // The Journal's scrubber: drag to a month, tap for the calendar.
                .entriesScrubber(entries, proxy: proxy)
                }
            }
        }
        .refreshDots { await load(reset: true) }
        // The first time, a spinner until the first page is in; after that, what's loaded shows
        // at once, and loads again from the top only if entries changed since (shown meanwhile).
        .task { if entries.isEmpty || pages.stale { await load(reset: true) } }
        // A photo that was still processing is ready: its square shows it.
        .onChange(of: model.photosFinished) { Task { await refreshNewest() } }
    }

    /// The newest page again, laid over what's loaded (a photo just finished is among the
    /// latest), so someone far down the grid keeps their place and the pages under it.
    private func refreshNewest() async {
        let pages = self.pages // this account's, held through the request (see `load`)
        guard !pages.entries.isEmpty, let result = try? await model.photoEntries(page: 1) else { return }
        let fresh = Dictionary(result.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(pages.entries.map(\.id))
        pages.entries = result.entries.filter { !known.contains($0.id) } + pages.entries.map { fresh[$0.id] ?? $0 }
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
