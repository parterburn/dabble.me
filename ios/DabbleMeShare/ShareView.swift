import SwiftUI
import UIKit

/// The Share sheet: a few words of your own, then what's being shared (photos, pages, songs),
/// saved into today's entry.
struct ShareView: View {
    @Bindable var model: ShareModel
    @FocusState private var writing: Bool

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(Color("Paper").ignoresSafeArea())
                .navigationTitle("Dabble me.")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
        }
        .tint(Color("AccentColor"))
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if model.phase == .signedOut {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { model.cancel() }
            }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { model.cancel() }
                    .disabled(model.phase == .saved)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await model.save() } }
                    .bold()
                    .disabled(!model.canSave)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .signedOut:
            signedOut
        case .ready, .saving, .saved:
            compose
                .overlay { status }
                .disabled(model.phase != .ready)
        }
    }

    private var signedOut: some View {
        VStack(spacing: 12) {
            icon("slab-lock", size: 28)
            Text("Sign in to Dabble Me first")
                .font(.headline)
            Text("Open the Dabble Me app and sign in, then share this again.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var compose: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(dayLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                ZStack(alignment: .topLeading) {
                    if model.text.isEmpty {
                        Text("Add a few words…")
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $model.text)
                        .focused($writing)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                }
                .font(.body)

                if !model.photos.isEmpty || model.readingPhotos > 0 { photoRow }
                ForEach(model.links, id: \.url) { link in
                    attachment(icon: "slab-link", title: link.title ?? ShareDocument.displayAddress(link.url),
                               detail: link.title == nil ? nil : link.url.host()?.replacingOccurrences(of: "www.", with: ""))
                }
                ForEach(model.songs, id: \.url) { song in
                    attachment(icon: "slab-music", title: song.title ?? "Spotify song", detail: "Spotify")
                }
                notes
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { writing = true }
    }

    private var photoRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(model.photos.enumerated()), id: \.offset) { index, photo in
                    if let image = UIImage(data: photo.thumbnail) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .opacity(model.photosAllowed && index < model.photoCapacity ? 1 : 0.4)
                    }
                }
                ForEach(0..<model.readingPhotos, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.quaternary)
                        .frame(width: 72, height: 72)
                        .overlay { ProgressView() }
                }
            }
        }
        .accessibilityLabel(model.photos.count == 1 ? "1 photo" : "\(model.photos.count) photos")
    }

    private func attachment(icon name: String, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            icon(name, size: 18)
                .foregroundStyle(Color("AccentColor"))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }

    @ViewBuilder
    private var notes: some View {
        if !model.photos.isEmpty, !model.photosAllowed {
            Text("Photos are part of Dabble Me PRO, so they won't be added.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        if model.photosLeftOut > 0 {
            let count = model.photosLeftOut == 1 ? "1 photo can't be added." : "\(model.photosLeftOut) photos can't be added."
            Text(model.hasPhotoToday ? "\(count) An entry holds up to \(ShareModel.maxPhotos), and today's already has one."
                                     : "\(count) An entry holds up to \(ShareModel.maxPhotos).")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        if let error = model.error {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                icon("slab-triangle-exclamation", size: 13)
                Text(error)
            }
            .font(.footnote)
            .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch model.phase {
        case .saving(let label):
            HStack(spacing: 10) {
                ProgressView()
                Text(label)
            }
            .statusCapsule()
        case .saved:
            HStack(spacing: 8) {
                icon("slab-check", size: 16)
                    .foregroundStyle(Color("AccentColor"))
                Text(model.hasEntryToday == true ? "Added to today's entry" : "Saved")
            }
            .statusCapsule()
        default:
            EmptyView()
        }
    }

    /// "Adds to today's entry · Tuesday, December 16", once it's known whether there is one.
    private var dayLine: String {
        let date = model.day.formatted(.dateTime.weekday(.wide).month(.wide).day())
        switch model.hasEntryToday {
        case true?: return "Adds to today's entry · \(date)"
        case false?: return "Today's entry · \(date)"
        case nil: return date
        }
    }

    private func icon(_ name: String, size: CGFloat) -> some View {
        Image(name)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

private extension View {
    func statusCapsule() -> some View {
        font(.subheadline.weight(.medium))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
