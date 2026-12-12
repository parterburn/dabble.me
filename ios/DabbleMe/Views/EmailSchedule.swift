import SwiftUI

/// The account's notification settings on dabble.me (GET/PATCH /api/v1/email_schedule): when the
/// daily email goes out, and which past entries a notification can carry, push or email. One
/// copy for Settings' rows and their pages. A change shows right away, then saves: one request
/// at a time, always sending the latest whole schedule, so taps made while a save is in flight
/// go together once it returns, requests can't land out of order, and an older response never
/// overwrites a newer choice.
@MainActor
@Observable
final class EmailScheduleStore {
    private(set) var schedule: EmailSchedule?
    var error: String?
    /// The schedule as the server last confirmed it (to roll back to), and the save queue.
    private var confirmed: EmailSchedule?
    private var generation = 0
    private var isSaving = false
    private var needsSave = false

    func load(with model: AppModel) async {
        guard schedule == nil else { return }
        schedule = try? await model.emailSchedule()
    }

    func save(with model: AppModel, _ apply: (inout EmailSchedule) -> Void) {
        guard var changed = schedule else { return }
        if confirmed == nil { confirmed = changed }
        apply(&changed)
        schedule = changed
        generation += 1
        needsSave = true
        if !isSaving { Task { await flush(model) } }
    }

    private func flush(_ model: AppModel) async {
        isSaving = true
        defer { isSaving = false }
        while needsSave, let current = schedule {
            needsSave = false
            let sent = generation
            do {
                // Filtering is PRO: free accounts don't send it (the server would refuse the save).
                let pro = current.canChooseDays
                let saved = try await model.updateEmailSchedule(
                    EmailScheduleUpdate(days: current.days, hour: current.hour, timezone: current.timezone,
                                        includePastEntries: current.includePastEntries,
                                        pastFilter: pro ? current.pastFilter : nil,
                                        includeOldEntries: pro ? current.includeOldEntries : nil))
                confirmed = saved
                if sent == generation { schedule = saved } // nothing newer is waiting
                // The push reminder carries the same past entries: built again with the choice.
                await ReminderScheduler.shared.settingsChanged(for: model)
                // And a Rewind widget's.
                WidgetSync.update(from: model)
            } catch is CancellationError {
                return
            } catch {
                // Back to what the server last confirmed, unless a newer change will be sent anyway.
                if sent == generation, !needsSave {
                    schedule = confirmed
                    self.error = error.localizedDescription
                }
            }
        }
    }
}

/// Settings → Reminders → Past Entry Filters: a summary row ("2 words", "None"), under Push,
/// Email and the widget, that opens what all three share.
struct PastEntriesRow: View {
    let store: EmailScheduleStore
    @Environment(AppModel.self) private var model

    /// Past entries start coming up, and so can be filtered, with more than five entries.
    @MainActor static func showsWords(_ model: AppModel) -> Bool { (model.me?.entryCount ?? 0) > 5 }

    var body: some View {
        // Nothing to filter yet (a new journal): no row.
        if Self.showsWords(model) || (store.schedule.map { $0.canChooseDays && $0.hasOldEntries } ?? false) {
            PaneLink {
                PastEntriesView(store: store)
            } label: {
                LabeledContent("Past Entry Filters", value: summary)
            }
            .disabled(store.schedule == nil)
        }
    }

    private var summary: String {
        guard let schedule = store.schedule else { return "" }
        let words = schedule.pastFilter.split(separator: ",").count
        let parts = [words == 0 ? nil : words == 1 ? "1 word" : "\(words) words",
                     schedule.hasOldEntries && !schedule.includeOldEntries ? "Past year" : nil].compactMap { $0 }
        return parts.isEmpty ? "None" : parts.joined(separator: " · ")
    }
}

/// Which past entries can come up to look back on, in the push reminder, the daily email and
/// the widget alike (the account's own, like the web settings; PRO): words that leave entries
/// out, and whether entries over a year old can. (Whether each shows the entry itself is its
/// own switch, on its own page.) Saves as you change it.
struct PastEntriesView: View {
    let store: EmailScheduleStore
    @Environment(AppModel.self) private var model
    /// A word being typed; added on Return, a comma, Add, or on leaving the page.
    @State private var newWord = ""
    @FocusState private var filterFocused: Bool

    /// Words to leave out are offered once the journal has a few entries.
    private var showsWords: Bool { PastEntriesRow.showsWords(model) }

    var body: some View {
        @Bindable var store = store
        Form {
            if let schedule = store.schedule {
                // Words to leave out: once there are a few entries for a past one to be picked from.
                if showsWords {
                    Section {
                        // Each word a chip with its own ×; a field under them adds one. (PRO, like
                        // the web; greyed out for free accounts.)
                        let words = Self.words(in: schedule.pastFilter)
                        if !words.isEmpty {
                            FlowLayout(spacing: 8) {
                                ForEach(words, id: \.self) { word in wordChip(word) }
                            }
                            .padding(.vertical, 6)
                            .disabled(!schedule.canChooseDays)
                        }
                        HStack {
                            TextField(words.isEmpty ? "Add a word, like work" : "Add another word", text: $newWord)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.done)
                                .focused($filterFocused)
                                .onSubmit(addWord)
                                // A comma ends a word, as it always did in this field.
                                .onChange(of: newWord) { _, typed in
                                    if typed.contains(",") { addWord() }
                                }
                            if !newWord.trimmingCharacters(in: .whitespaces).isEmpty {
                                Button("Add", action: addWord)
                                    .fontWeight(.medium)
                            }
                        }
                        .disabled(!schedule.canChooseDays)
                    } header: {
                        Text("Leave Out Entries With")
                    } footer: {
                        if !schedule.canChooseDays {
                            Text("Leaving out entries is part of Dabble Me PRO.")
                        } else if !schedule.pastFilter.isEmpty {
                            Text("\(schedule.filteredCount == 1 ? "1 entry is" : "\(schedule.filteredCount.formatted()) entries are") left out of the past entries in push notifications, emails and the widget.")
                        } else {
                            Text("Entries with these words never come up as past entries in push notifications, emails or the widget.")
                        }
                    }
                }
                // For a journal that goes back over a year (PRO). The switch is the account's
                // setting turned round: on, a past entry is last year's from this day or else
                // one from the past 12 months, never one from further back.
                if schedule.canChooseDays, schedule.hasOldEntries {
                    Section {
                        Toggle("Limit Entries to the Past Year", isOn: Binding(get: { !schedule.includeOldEntries }, set: { on in
                            store.save(with: model) { $0.includeOldEntries = !on }
                        }))
                    } footer: {
                        Text("With this on, a past entry is last year's from this day, or else one from the past 12 months.")
                    }
                }
            }
        }
        .onDisappear(perform: addWord)
        .slabBackButton()
        .navigationTitle("Past Entry Filters")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't save your settings", isPresented: .present($store.error)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.error ?? "")
        }
    }

    /// The words in the account's comma-separated filter, as typed (empty ones dropped).
    static func words(in filter: String) -> [String] {
        filter.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func wordChip(_ word: String) -> some View {
        HStack(spacing: 6) {
            Text(word)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.tint)
                .lineLimit(1)
            Button { remove(word) } label: {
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
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
        .accessibilityElement(children: .contain)
    }

    /// Adds what's typed (each part, when it holds commas), leaving out a word already there.
    private func addWord() {
        guard let schedule = store.schedule, schedule.canChooseDays else { return }
        let typed = Self.words(in: newWord)
        newWord = ""
        var words = Self.words(in: schedule.pastFilter)
        for word in typed where !words.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) {
            words.append(word)
        }
        let joined = words.joined(separator: ", ")
        guard joined != schedule.pastFilter else { return }
        store.save(with: model) { $0.pastFilter = joined }
    }

    private func remove(_ word: String) {
        guard let schedule = store.schedule, schedule.canChooseDays else { return }
        let words = Self.words(in: schedule.pastFilter).filter { $0 != word }
        store.save(with: model) { $0.pastFilter = words.joined(separator: ", ") }
    }
}

/// Settings → Reminders → Email: a summary row ("Mon, Wed, Fri · 8 PM") that opens a page
/// for the days, hour and time zone of the "How was your day?" email. PRO; greyed out for free
/// accounts.
struct EmailScheduleRow: View {
    let store: EmailScheduleStore
    @Environment(AppModel.self) private var model

    var body: some View {
        PaneLink {
            EmailScheduleView(store: store)
        } label: {
            LabeledContent("Email", value: store.schedule.map(Self.summary) ?? "")
        }
        // (Free accounts too: on or off for Sundays, and whether it shows a past entry.)
        .disabled(store.schedule == nil)
    }

    /// "Every day · 8 PM", "Weekdays · 7 AM", "Sundays · 8 PM", "Mon, Wed, Fri · 9 PM", "Off".
    static func summary(_ schedule: EmailSchedule) -> String {
        let days = EmailSchedule.allDays.filter(schedule.days.contains)
        let when: String
        switch days {
        case []: return "Off"
        case EmailSchedule.allDays: when = "Every day"
        case ["Mon", "Tue", "Wed", "Thu", "Fri"]: when = "Weekdays"
        case ["Sun", "Sat"]: when = "Weekends"
        case let one where one.count == 1:
            when = Calendar.current.weekdaySymbols[EmailSchedule.allDays.firstIndex(of: one[0]) ?? 0] + "s"
        default: when = days.joined(separator: ", ")
        }
        return "\(when) · \(EmailScheduleView.hourLabel(schedule.hour))"
    }
}

/// The Email Notifications page, like Push Notifications: a switch, and under it (while it's on)
/// which days, what hour and in which time zone the daily email goes out. Off is no days; back on
/// is the days it had before. Saves as you change it. (Which past entry it includes is on Past
/// Entries.)
struct EmailScheduleView: View {
    let store: EmailScheduleStore
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var store = store
        Form {
            if let schedule = store.schedule {
                Section {
                    Toggle("Email Notifications", isOn: Binding(get: { !schedule.days.isEmpty }, set: { on in
                        store.save(with: model) { schedule in
                            if on {
                                // The days it had, or Sunday (what a new account starts with).
                                let before = (schedule.previousDays ?? []).filter { schedule.canChooseDays || $0 == "Sun" }
                                schedule.days = before.isEmpty ? ["Sun"] : before
                            } else {
                                schedule.previousDays = schedule.days
                                schedule.days = []
                            }
                        }
                    }))
                } footer: {
                    Text("A \"How was your day?\" email on the days you choose. Reply to it and your reply is that day's entry.")
                }
            }
            if let schedule = store.schedule, !schedule.days.isEmpty {
                Section {
                    DayPicker(days: schedule.days, canChooseAll: schedule.canChooseDays) { days in
                        // The last day switched off turns the email off, keeping it to come back to.
                        store.save(with: model) { schedule in
                            if days.isEmpty { schedule.previousDays = schedule.days }
                            schedule.days = days
                        }
                    }
                } header: {
                    Text("Days")
                }
                Section {
                    Picker("Time", selection: Binding(get: { schedule.hour }, set: { hour in
                        store.save(with: model) { $0.hour = hour }
                    })) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text(Self.hourLabel(hour)).tag(hour)
                        }
                    }
                    PaneLink {
                        TimeZonePicker(zones: schedule.timeZones, selected: schedule.timezone) { zone in
                            store.save(with: model) { $0.timezone = zone }
                        }
                    } label: {
                        LabeledContent("Time Zone", value: Self.shortName(schedule.timezone))
                    }
                }
                Section {
                    Toggle("Include Past Entry", isOn: Binding(get: { schedule.includePastEntries }, set: { on in
                        // The push reminder keeps what it had, now as its own.
                        if ReminderSettings.includesPastEntry == nil {
                            UserDefaults.standard.set(schedule.includePastEntries, forKey: ReminderSettings.includesPastEntryKey)
                        }
                        store.save(with: model) { $0.includePastEntries = on }
                    }))
                } footer: {
                    Text("Adds one of your past entries to each email. With this off, the email only says how many entries you have from this day in past years.")
                }
            }
        }
        .animation(.default, value: store.schedule?.days.isEmpty)
        .slabBackButton()
        .navigationTitle("Email Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Couldn't save your email schedule", isPresented: .present($store.error)) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.error ?? "")
        }
    }

    static func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// "Pacific Time (US & Canada)" → "Pacific Time".
    static func shortName(_ zone: String) -> String {
        zone.replacingOccurrences(of: " (US & Canada)", with: "")
    }
}

/// S M T W T F S toggles. For the email, free accounts can only turn Sunday on or off.
struct DayPicker: View {
    let days: [String]
    let canChooseAll: Bool
    let onChange: ([String]) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(EmailSchedule.allDays, id: \.self) { day in
                let on = days.contains(day)
                let locked = !canChooseAll && day != "Sun"
                Button {
                    let updated = on ? days.filter { $0 != day } : days + [day]
                    onChange(EmailSchedule.allDays.filter(updated.contains))
                } label: {
                    Text(day.prefix(1))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(on ? AnyShapeStyle(Color("OnAccent")) : AnyShapeStyle(.primary))
                        .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.12)), in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(locked)
                .opacity(locked ? 0.35 : 1)
                .accessibilityLabel(Calendar.current.weekdaySymbols[EmailSchedule.allDays.firstIndex(of: day) ?? 0])
                .accessibilityValue(on ? "On" : "Off")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

private struct TimeZonePicker: View {
    let zones: [EmailSchedule.TimeZoneOption]
    let selected: String
    let onSelect: (String) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    /// This device's zone, when the list has it (matched by IANA identifier).
    private var deviceZone: EmailSchedule.TimeZoneOption? {
        zones.first { $0.iana == TimeZone.current.identifier }
    }

    private var filtered: [EmailSchedule.TimeZoneOption] {
        query.isEmpty ? zones : zones.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if query.isEmpty, let deviceZone, deviceZone.name != selected {
                Section {
                    Button("Use This Device's Time Zone (\(EmailScheduleView.shortName(deviceZone.name)))") { pick(deviceZone.name) }
                }
            }
            ForEach(filtered) { zone in
                Button {
                    pick(zone.name)
                } label: {
                    HStack {
                        Text(zone.name).foregroundStyle(.primary)
                        Spacer()
                        Text("GMT\(zone.offset)").foregroundStyle(.secondary).monospacedDigit()
                        if zone.name == selected {
                            appIcon("slab-check").foregroundStyle(.tint)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search time zones")
        .slabBackButton()
        .navigationTitle("Time Zone")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pick(_ name: String) {
        onSelect(name)
        dismiss()
    }
}
