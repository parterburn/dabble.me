import SwiftUI

/// Settings → Manage Hashtags (PRO): a date for a #tag (a birthday, an anniversary), so entries
/// show how long it had been ("3 years and 4 months"), like the web settings' dated tags. Change a
/// date in place, swipe (or Edit) to remove, or add one from the tags you use or by name.
struct TagDatesView: View {
    @Environment(AppModel.self) private var model
    @State private var list: TagDateList?
    @State private var loadError: String?
    @State private var error: String?
    @State private var adding: String?
    /// Dates picked but not saved yet (by tag id), and the tags with a save in flight: one save at a
    /// time per tag, always sending the latest pick, so the last date chosen is the one that sticks.
    @State private var picked: [Int: String] = [:]
    @State private var saving: Set<Int> = []
    /// The tag whose calendar is open.
    @State private var choosing: TagDate?
    /// `model.tagDatesChanged` as of the last load: a date set from an entry (another tab) while
    /// this page stayed open loads it again when it's back on screen.
    @State private var loadedChanges = 0

    var body: some View {
        Group {
            if let list {
                Form {
                    Section {
                        if list.hashtags.isEmpty {
                            Text("No dated hashtags yet.")
                                .foregroundStyle(.listNote)
                        }
                        ForEach(list.hashtags) { item in
                            // Our own date button, so every date reads the same ("May 3, 2014"); the
                            // system's compact picker mixes in "2/18/18" for some. Tap for a calendar.
                            HStack {
                                Text("#\(item.tag)")
                                Spacer(minLength: 8)
                                Button {
                                    choosing = item
                                } label: {
                                    Text(shownDate(item))
                                        .monospacedDigit()
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Date Picker \(shownDate(item))")
                            }
                        }
                        .onDelete { offsets in
                            let items = offsets.map { list.hashtags[$0] }
                            Task { for item in items { await remove(item) } }
                        }
                    } footer: {
                        Text("Entries with a dated hashtag show how long it had been, like a child's age or years since an anniversary.").listNote()
                    }

                    Section {
                        ForEach(list.suggestions, id: \.self) { tag in
                            Button { adding = tag } label: {
                                Label("#\(tag)", icon: "slab-plus")
                            }
                        }
                        Button { adding = "" } label: {
                            Label("Another Hashtag…", icon: "slab-plus")
                        }
                    } header: {
                        Text("Add a Date").listHeading()
                    } footer: {
                        Group {
                            if !list.suggestions.isEmpty {
                                Text("Hashtags you've used lately.")
                            }
                        }
                        .listNote()
                    }
                }
                .paperList()
            } else if let loadError {
                ContentUnavailableView {
                    Label("Couldn't load your hashtags", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Try Again") { Task { await load() } }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .paperPage() // While it loads, too.
        .toolbar {
            if list?.hashtags.isEmpty == false { EditButton() }
        }
        .slabBackButton()
        .navigationTitle("Manage Hashtags")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { adding.map(NewTag.init) }, set: { adding = $0?.tag })) { new in
            AddTagDateSheet(tag: new.tag) { tag, date in
                await add(tag: tag, date: date)
            }
        }
        .sheet(item: $choosing) { item in
            NavigationStack {
                DatePicker("#\(item.tag)", selection: Binding(get: { pickedDate(item) }, set: { pick(item, $0) }),
                           displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding(.horizontal)
                    .navigationTitle("#\(item.tag)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { choosing = nil }
                        }
                    }
            }
            .presentationDetents([.medium])
        }
        .alert("Couldn't save", isPresented: .present($error)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .task { if list == nil { await load() } }
        .onAppear {
            if list != nil, model.tagDatesChanged != loadedChanges { Task { await load() } }
        }
    }

    private struct NewTag: Identifiable {
        let tag: String
        var id: String { tag }
    }

    private func load() async {
        loadedChanges = model.tagDatesChanged
        do {
            list = try await model.tagDates()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// The date being picked, or else the saved one: read from the list, not from `item`, which
    /// (in the calendar's sheet) is the tag as it was when the sheet opened. Once a pick had
    /// saved, the calendar went back to that older date.
    private func pickedDate(_ item: TagDate) -> Date {
        JournalDay(picked[item.id] ?? savedDate(item.id) ?? item.date)?.localDate ?? .now
    }

    /// "May 3, 2014", for every tag.
    private func shownDate(_ item: TagDate) -> String {
        pickedDate(item).formatted(.dateTime.month(.abbreviated).day().year())
    }

    private func pick(_ item: TagDate, _ date: Date) {
        picked[item.id] = JournalDay(localDate: date).iso
        if !saving.contains(item.id) { Task { await save(item.id) } }
    }

    private func savedDate(_ id: Int) -> String? {
        list?.hashtags.first { $0.id == id }?.date
    }

    private func save(_ id: Int) async {
        saving.insert(id)
        defer { saving.remove(id) }
        while let want = picked[id], want != savedDate(id) {
            do {
                let saved = try await model.updateTagDate(id: id, date: want)
                if let index = list?.hashtags.firstIndex(where: { $0.id == id }) { list?.hashtags[index] = saved }
            } catch {
                picked[id] = nil // back to the saved date
                self.error = error.localizedDescription
                return
            }
        }
        picked[id] = nil // the picker now matches what's saved
    }

    private func remove(_ item: TagDate) async {
        do {
            try await model.removeTagDate(id: item.id)
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Returns the problem, if any (the sheet stays open to fix it).
    private func add(tag: String, date: Date) async -> String? {
        do {
            _ = try await model.addTagDate(tag: tag, date: JournalDay(localDate: date).iso)
            await load()
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

/// Name (unless picked from your tags) and date for a new dated hashtag, or a new date for one
/// that has one (`saveTitle` "Save").
private struct AddTagDateSheet: View {
    let tag: String
    var saveTitle = "Add"
    let onSave: (String, Date) async -> String?
    @State private var name = ""
    @State private var error: String?
    @State private var date: Date
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    init(tag: String, date: Date = .now, saveTitle: String = "Add", onSave: @escaping (String, Date) async -> String?) {
        self.tag = tag
        self.saveTitle = saveTitle
        self.onSave = onSave
        _date = State(initialValue: date)
    }

    private var cleaned: String {
        name.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    }

    var body: some View {
        NavigationStack {
            Form {
                if tag.isEmpty {
                    HStack(spacing: 2) {
                        Text("#").foregroundStyle(.secondary)
                        TextField("Hashtag", text: $name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                DatePicker("Date", selection: $date, displayedComponents: .date)
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(Color.deleteRed)
                }
            }
            .paperList()
            .navigationTitle(tag.isEmpty ? "New Dated Hashtag" : "#\(tag)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveTitle) {
                        isSaving = true
                        Task {
                            error = await onSave(tag.isEmpty ? cleaned : tag, date)
                            isSaving = false
                            if error == nil { dismiss() }
                        }
                    }
                    .disabled(isSaving || (tag.isEmpty && cleaned.isEmpty))
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Opens the date sheet for a #tag held in an open entry ("Add Date", or "Edit Date" for a tag the
/// entry already shows dated). Only set where that works: PRO, in the open entry.
struct DateHashtagAction: Sendable {
    /// The entry's dated tags, lowercased.
    let datedTags: Set<String>
    let open: @MainActor (String) -> Void

    func title(for tag: String) -> String { datedTags.contains(tag.lowercased()) ? "Edit Date" : "Add Date" }
}

extension EnvironmentValues {
    @Entry var dateHashtag: DateHashtagAction? = nil
}

/// A tag's date, set from wherever the tag was held (an open entry): the Manage Hashtags form,
/// in a sheet, with the tag filled in. The tag's saved date, when it has one, is the one to
/// change ("Save"); otherwise this adds it.
struct HashtagDateSheet: View {
    let tag: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var existing: TagDate?
    @State private var loaded = false
    @State private var loadError: String?

    var body: some View {
        if loaded {
            AddTagDateSheet(tag: existing?.tag ?? tag, date: existing?.day?.localDate ?? .now,
                            saveTitle: existing == nil ? "Add" : "Save") { _, date in
                await save(date)
            }
        } else {
            NavigationStack {
                Group {
                    if let loadError {
                        ContentUnavailableView {
                            Label("Couldn't load your hashtags", systemImage: "exclamationmark.triangle")
                        } description: {
                            Text(loadError)
                        } actions: {
                            Button("Try Again") { Task { await load() } }
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("#\(tag)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .presentationDetents([.medium])
            .task { await load() }
        }
    }

    private func load() async {
        loadError = nil
        do {
            let list = try await model.tagDates()
            existing = list.hashtags.first { $0.tag.caseInsensitiveCompare(tag) == .orderedSame }
            loaded = true
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Returns the problem, if any (the sheet stays open to fix it).
    private func save(_ date: Date) async -> String? {
        let day = JournalDay(localDate: date).iso
        do {
            if let existing {
                _ = try await model.updateTagDate(id: existing.id, date: day)
            } else {
                _ = try await model.addTagDate(tag: tag, date: day)
            }
            // The Journal's rows show tags' ages too.
            Task { await model.refresh() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
