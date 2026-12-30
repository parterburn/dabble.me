import SwiftUI

/// Settings → Entry Templates: the writer's templates (open one to edit it, swipe to delete,
/// Edit to reorder), New Template, which one the reminder emails offer, and the library of
/// ready-made ones to add. They come with PRO: on Free it's the library to look through, and how many
/// of the writer's own are saved for then.
struct EntryTemplatesView: View {
    @Environment(AppModel.self) private var model
    @State private var templates = EntryTemplate.templates
    @State private var reminderID = EntryTemplate.reminderID ?? ""
    @State private var library: [LibraryTemplate] = []
    @State private var showingPro = false
    private var needsPro: Bool { model.me.map { !$0.isPro } ?? EntryTemplate.needsPro }
    /// Opened on its own (a sheet from the composer, with its own Done): no back arrow.
    var showsBack = true

    var body: some View {
        // A Form with a plain swipe to delete, as Dictation's Custom Vocabulary. Edit (with two
        // or more) is only for reordering.
        Form {
            if needsPro { proSection } else { ownSections }

            if !library.isEmpty {
                Section {
                    ForEach(library) { item in
                        PaneLink {
                            LibraryTemplateView(item: item, isAdded: isAdded(item), needsPro: needsPro) { add(item) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.name)
                                    if !needsPro, isAdded(item) {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tint)
                                            .accessibilityLabel("Added")
                                    }
                                }
                                if let credit = item.credit {
                                    Text(credit)
                                        .font(.footnote)
                                        .foregroundStyle(.listNote)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Library").listHeading()
                } footer: {
                    Text(needsPro ? "Tap one to see what's in it." : "Add one, then change it however you like.").listNote()
                }
            }
        }
        .paperList()
        .toolbar {
            if templates.count > 1, !needsPro { EditButton() }
        }
        .slabBackButton(shown: showsBack)
        .navigationTitle("Entry Templates")
        .navigationBarTitleDisplayMode(.inline)
        // Back from a template: its changes, or a new one.
        .onAppear {
            templates = EntryTemplate.templates
            reminderID = EntryTemplate.reminderID ?? ""
        }
        // A sync (an edit on the web, say) while this page is open: drawn, and opened, as it is now.
        .onReceive(NotificationCenter.default.publisher(for: EntryTemplate.didChange).receive(on: RunLoop.main)) { _ in
            templates = EntryTemplate.templates
            reminderID = EntryTemplate.reminderID ?? ""
        }
        .sheet(isPresented: $showingPro) { ProInfoView(feature: .templates) }
        .task { library = await TemplateLibrary.load(model) }
        .onChange(of: reminderID) {
            let chosen = reminderID.isEmpty ? nil : reminderID
            guard chosen != EntryTemplate.reminderID else { return }
            EntryTemplate.reminderID = chosen
            AccountSettings.changed(.reminderTemplate, model: model)
        }
    }

    @ViewBuilder
    private var ownSections: some View {
        Section {
            ForEach(templates) { template in
                PaneLink {
                    EntryTemplateView(template: template)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.name)
                        let summary = EntryTemplate.summary(template.runs)
                        if !summary.isEmpty {
                            Text(summary)
                                .font(.footnote)
                                .foregroundStyle(.listNote)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .onDelete { offsets in
                let ids = Set(offsets.map { templates[$0].id })
                store(EntryTemplate.templates.filter { !ids.contains($0.id) })
            }
            .onMove { from, to in
                var shown = templates
                shown.move(fromOffsets: from, toOffset: to)
                // In the order shown, with any that synced in since this page drew at the end.
                let latest = EntryTemplate.templates
                let latestIDs = Set(latest.map(\.id))
                let shownIDs = Set(shown.map(\.id))
                let kept = shown.compactMap { item in latestIDs.contains(item.id) ? latest.first { $0.id == item.id } : nil }
                store(kept + latest.filter { !shownIDs.contains($0.id) })
            }
            if templates.count < EntryTemplate.maxTemplates {
                PaneLink {
                    EntryTemplateView()
                } label: {
                    Label("New Template", icon: "slab-plus")
                        .foregroundStyle(.tint)
                }
            }
        } header: {
            Text("Your Templates").listHeading()
        } footer: {
            Group {
                if EntryTemplate.isTooLong(templates) {
                    Text("Too long to save to your account: a template can have up to 10,000 characters, and all of them 50,000. They're kept on this iPhone until one's shorter.")
                        .foregroundStyle(.red)
                } else if templates.count > 1 {
                    Text("An empty entry offers the one you used last at the bottom. Tap + to start from it; the arrows pick another.")
                } else {
                    Text("An empty entry offers your template at the bottom. Tap + to start from it.")
                }
            }
            .listNote()
        }

        if !templates.isEmpty {
            Section {
                Picker("Include in Emails", selection: $reminderID) {
                    Text("None").tag("")
                    ForEach(templates) { template in
                        Text(template.name).tag(template.id)
                    }
                }
            } header: {
                Text("Reminder Emails").listHeading()
            } footer: {
                Text("Adds a link to your reminder emails that starts a new email with this template filled in.").listNote()
            }
        }
    }

    private var proSection: some View {
        Section {
            Button(model.me?.sellsInApp == true ? "See PRO Plans" : "About PRO") { showingPro = true }
        } header: {
            Text(templates.isEmpty ? "Start from a Template" : "Your Templates").listHeading()
        } footer: {
            Text(savedNote).listNote()
        }
    }

    private var savedNote: String {
        switch templates.count {
        case 0: "With PRO, an entry can start from your own questions, or from any template below."
        case 1: "Your template is saved. It comes with PRO, and will be here if you upgrade."
        default: "Your \(templates.count) templates are saved. They come with PRO, and will be here if you upgrade."
        }
    }

    private func isAdded(_ item: LibraryTemplate) -> Bool {
        templates.contains { $0.library == item.key }
    }

    private func add(_ item: LibraryTemplate) {
        let latest = EntryTemplate.templates
        guard latest.count < EntryTemplate.maxTemplates else { return }
        store(latest + [.new(name: item.name, runs: item.runs, library: item.key)])
    }

    /// Each change is made to the list as it is now, not as this page drew it: a sync while
    /// the page was open (from the web, say) may have changed it.
    private func store(_ list: [SavedTemplate]) {
        EntryTemplate.templates = list
        templates = list
        reminderID = EntryTemplate.reminderID ?? ""
        AccountSettings.changed(.entryTemplates, model: model)
    }
}

/// A library template: what it's for, whose it is, and its headings, with Add.
private struct LibraryTemplateView: View {
    let item: LibraryTemplate
    let isAdded: Bool
    /// On Free, Add shows what PRO is instead.
    let needsPro: Bool
    let add: () -> Void
    @State private var added = false
    @State private var showingPro = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.system(.title2, design: .serif, weight: .semibold))
                    if let credit = item.credit {
                        Text(credit)
                            .font(.subheadline)
                            .foregroundStyle(.listNote)
                    }
                }
                Text(item.blurb)
                Text(EntryTemplate.preview(item.runs))
                    .font(Font(RichText.Style.journal.baseFont))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .well(cornerRadius: 12)
                Button {
                    if needsPro { showingPro = true; return }
                    add()
                    added = true
                    HoldHaptic.play()
                    dismiss()
                } label: {
                    Text(needsPro ? "Add with PRO" : isAdded || added ? "Add Another Copy" : "Add to My Templates")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(20)
        }
        .paperPage()
        .slabBackButton()
        .sheet(isPresented: $showingPro) { ProInfoView(feature: .templates) }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
