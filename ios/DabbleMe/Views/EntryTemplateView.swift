import SwiftUI

/// Settings → Entry Templates → one template: its name, and the headings or questions an entry
/// can start from, written and formatted as an entry is. Kept as it's typed. A new one (`id`
/// nil) is added to the list once it has words.
struct EntryTemplateView: View {
    /// What it's for, in a line over the template.
    static let note = "Leave blank lines where the writing goes."

    @Environment(AppModel.self) private var model
    @State private var editor: RichTextEditorModel
    @State private var name: String
    /// The template's id, once it's in the list.
    @State private var id: String?

    init(template: SavedTemplate? = nil) {
        // The template as it is now (a sync may have changed it since the list drew), by its id.
        let template = template.map { shown in EntryTemplate.templates.first { $0.id == shown.id } ?? shown }
        _editor = State(initialValue: RichTextEditorModel(typed: template?.runs ?? []))
        _name = State(initialValue: template?.name ?? "")
        _id = State(initialValue: template?.id)
    }

    var body: some View {
        // B, I and U, always: as in an entry's bar, and the only buttons here. The note is
        // part of the page and scrolls away with the template, not pinned above it, so the
        // template has the page's whole height to be written in.
        RichTextEditor(model: editor, trailing: AnyView(formatButtons.foregroundStyle(.tint)),
                       barKey: "\(editor.isBold)|\(editor.isItalic)|\(editor.isUnderlined)",
                       note: Self.note)
            .overlay(alignment: .topLeading) {
                if editor.isEmpty {
                    Text("What went well today?")
                        .font(Font(RichText.Style.journal.baseFont.with(bold: true, italic: false)))
                        .foregroundStyle(.tertiary)
                        .padding(.top, editor.textTop)
                        .padding(.leading, 17)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    TextField("Name", text: $name)
                        .font(.headline)
                        .submitLabel(.done)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 10)
                        .accessibilityLabel("Template Name")
                    Divider()
                }
                .background(Color(.systemBackground))
            }
            .background(Color(.systemBackground))
            .slabBackButton()
            .navigationTitle(id == nil ? "New Template" : "Edit Template")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { editor.allowsLinks = false }
            .onChange(of: editor.revision) { save() }
            .onChange(of: name) { save(force: true) }
            .onDisappear {
                save()
                // Sent to the account once, on the way out, not on every letter typed.
                AccountSettings.sync(with: model)
            }
    }

    /// Bold, italic and underline, the same letters as an entry's bar: for the selected words or,
    /// with none, for what's typed next. Each is lit while it's on.
    private var formatButtons: some View {
        HStack(spacing: 6) {
            FormatButton(name: "Bold", letter: .bold, isOn: editor.isBold) { editor.toggleBold() }
            FormatButton(name: "Italic", letter: .italic, isOn: editor.isItalic) { editor.toggleItalic() }
            FormatButton(name: "Underline", letter: .underline, isOn: editor.isUnderlined) { editor.toggleUnderline() }
        }
    }

    private var cleanName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? EntryTemplate.defaultName : String(trimmed.prefix(60))
    }

    private func save(force: Bool = false) {
        guard force || editor.isDirty else { return }
        let runs = editor.isEmpty ? [] : editor.typedRuns
        var list = EntryTemplate.templates
        if let id, let index = list.firstIndex(where: { $0.id == id }) {
            list[index].name = cleanName
            list[index].runs = runs
        } else {
            // A new one goes in the list once there's something in it.
            guard !runs.isEmpty, list.count < EntryTemplate.maxTemplates else { return }
            let template = SavedTemplate.new(name: cleanName, runs: runs)
            id = template.id
            list.append(template)
        }
        EntryTemplate.templates = list
        // On the account too, so signing out or a new phone doesn't lose it.
        AccountSettings.markPending(.entryTemplates)
    }
}
