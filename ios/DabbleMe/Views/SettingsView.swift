import StoreKit
import SwiftUI
import UIKit

/// The Settings tab. Its rows, and those of the pages they open, carry no icons: every row does or
/// none does, and the words say it. (Buttons that add something keep their plus.)
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(ShakeSetting.storageKey) private var shakeForRandomEntry = true
    @Environment(\.openURL) private var openURL
    @State private var confirmingSignOut = false
    @AppStorage(AppTheme.storageKey) private var theme = AppTheme.system
    @AppStorage(ReminderSettings.enabledKey) private var dailyReminder = false
    /// The time set for it, or `followsEmail` until one is: then it's the daily email's.
    @AppStorage(ReminderSettings.timeKey) private var reminderTime = ReminderSettings.followsEmail
    @AppStorage(ReminderSettings.emailTimeKey) private var emailTime = ReminderSettings.defaultTime
    @AppStorage(ReminderSettings.daysKey) private var reminderDays = EmailSchedule.allDays.joined(separator: ",")
    /// The account's email schedule and past-entry choices, shared by the Reminders rows.
    @State private var emailSchedule = EmailScheduleStore()
    @AppStorage(JournalIntelligence.enabledKey) private var onDeviceAI = true
    @AppStorage(DictationSettings.enabledKey) private var dictationEnabled = true
    @AppStorage(DictationSettings.styleKey) private var dictationStyle = DictationStyle.polished

    var body: some View {
        NavigationStack {
            List {
                if let me = model.me {
                    Section {
                        // Name, email, passkey, Account Security, Export Entries, Sign Out and Delete Account,
                        // on a page of their own.
                        PaneLink {
                            AccountSettingsView()
                        } label: {
                            LabeledContent("Account", value: me.email)
                        }
                        if me.appleAccountToken != nil {
                            // The plan, and PRO bought here (or managed, when it was bought here).
                            PaneLink {
                                PlanView()
                            } label: {
                                LabeledContent("Plan", value: me.isPro ? "PRO" : "Free")
                            }
                        } else {
                            // An older server, which can't take an in-app purchase. Nothing here
                            // points to buying PRO outside the app.
                            LabeledContent("Plan", value: me.isPro ? "PRO" : "Free")
                        }
                    } header: {
                        accountHeading
                    }
                } else {
                    // The account hasn't loaded (offline, or a request failed), so there's no
                    // Account page to open: keep Sign Out here, so a stuck session can still end.
                    Section {
                        Button("Sign Out", role: .destructive) { confirmingSignOut = true }
                            .confirmationDialog("Sign out of Dabble Me?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                                Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
                            } message: {
                                Text(UnsentEntries.shared.signOutWarning + "Your account couldn't load. Signing out here signs out this device only.")
                            }
                    } header: {
                        accountHeading
                    }
                }

                remindersSection
                writingSection
                intelligenceSection

                Section {
                    PaneLink {
                        AccessibilitySettingsView()
                    } label: {
                        LabeledContent("Theme", value: theme.label)
                    }
                    // Shaking the phone brings up a random entry; off for anyone it surprises.
                    Toggle("Shake for Random Entry", isOn: $shakeForRandomEntry)
                    lockToggle
                } header: {
                    Text("App").listHeading()
                }

                Section {
                    // Connecting happens on the web (OAuth on dabble.me, PRO only);
                    // the guide links to Claude's and ChatGPT's directories.
                    if let connectors = model.me?.aiConnectors {
                        Link(destination: connectors.guideUrl) {
                            ExternalLinkLabel("Claude/ChatGPT Connector")
                        }
                    }
                    Link(destination: AppConfig.webURL("support")) {
                        ExternalLinkLabel("Help & Support")
                    }
                    Link(destination: AppConfig.webURL("privacy")) {
                        ExternalLinkLabel("Privacy Policy")
                    }
                    Link(destination: AppConfig.webURL("terms")) {
                        ExternalLinkLabel("Terms")
                    }
                } footer: {
                    // The app's name and version, centered at the foot: a tap goes to its page.
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                       let page = URL(string: "https://dabble.me/journal-app") {
                        Button { openURL(page) } label: {
                            Text("Dabble Me for iOS \(version)")
                                .font(.footnote)
                                .foregroundStyle(.listNote)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 20)
                                .padding(.bottom, 28)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the app's page on dabble.me")
                    }
                }
            }
            .paperList()
            // The first heading sits near the top: no page title over it, as the tab says Settings.
            .contentMargins(.top, 8, for: .scrollContent)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbarVisibility(.hidden, for: .navigationBar) // like Today: no empty bar above it
        }
        // A name save that failed, from the Name page (on Done or on going Back). On the stack,
        // so it shows over the Name page too.
        .alert("Couldn't sign out of all devices", isPresented: Binding(
            get: { model.signOutEverywhereError != nil },
            set: { if !$0 { model.signOutEverywhereError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.signOutEverywhereError ?? "")
        }
        .alert("Couldn't save your name", isPresented: Binding(
            get: { model.nameSaveError != nil },
            set: { if !$0 { model.nameSaveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.nameSaveError ?? "")
        }
    }
}

private extension SettingsView {
    /// Over the first rows, whether or not the account has loaded.
    var accountHeading: some View { Text("Account Settings").listHeading() }

    // MARK: - Reminders (each on a page of its own)

    @ViewBuilder
    var remindersSection: some View {
        Section {
            // Each kind on a page of its own; then what any of them can look back on.
            PaneLink {
                PushReminderView(emailShowsPastEntry: emailSchedule.schedule?.includePastEntries ?? true)
            } label: {
                LabeledContent("Push", value: ReminderSettings.summary(enabled: dailyReminder, days: ReminderSettings.days(from: reminderDays),
                                                                       minutes: reminderTime >= 0 ? reminderTime : emailTime))
            }
            // The widget's a nudge to write too, and its look backs are the reminders' own.
            PaneLink {
                WidgetSettingsView()
            } label: {
                let _ = model.widgetChoiceChanges // redrawn when the choice changes
                LabeledContent("Home Screen Widget", value: WidgetSnapshot.content.source.title)
            }
            EmailScheduleRow(store: emailSchedule)
            PastEntriesRow(store: emailSchedule)
        } header: {
            Text("Reminders").listHeading()
        }
        .task { await emailSchedule.load(with: model) }
    }

    // MARK: - Writing (what the composer starts from and offers)

    var writingSection: some View {
        Section {
            // What an entry can start from: the writer's templates, and the library to add from.
            PaneLink {
                EntryTemplatesView()
            } label: {
                Text("Entry Templates")
            }
            // Dates for #tags (PRO, like the web settings); greyed out for free accounts.
            if let me = model.me {
                PaneLink {
                    TagDatesView()
                } label: {
                    Text("Manage Hashtags")
                }
                .disabled(!me.isPro)
            }
            // The composer's microphone: on or off, Polished or Verbatim, and words to expect.
            if Dictation.isSupported {
                PaneLink {
                    DictationSettingsView()
                } label: {
                    LabeledContent("Dictation", value: dictationEnabled ? dictationStyle.label : "Off")
                }
            }
            // Which calendars the composer's lightbulb lists the day's events from.
            PaneLink {
                CalendarSettingsView()
            } label: {
                Text("Calendars")
            }
        } header: {
            Text("Writing").listHeading()
        }
    }

    // MARK: - On-device AI

    @ViewBuilder
    var intelligenceSection: some View {
        if JournalIntelligence.isSupported {
            Section {
                Toggle("Apple Intelligence", isOn: $onDeviceAI)
            } header: {
                Text("On-Device AI").listHeading()
            } footer: {
                Text("Reflections on your entries, a daily writing prompt from your recent days, and hashtag suggestions as you write. They run on this device with Apple Intelligence; your journal isn't sent anywhere for them.").listNote()
            }
        }
    }

    // MARK: - Lock

    /// Face ID (or Touch ID) to open the app: the last of the App rows.
    private var lockToggle: some View {
        let lock = model.lock
        return Toggle("Require \(lock.methodName)", isOn: Binding(
            get: { lock.isEnabled },
            set: { enabled in
                Task {
                    await lock.setEnabled(enabled)
                    WidgetSync.update(from: model)
                }
            }
        ))
        .disabled(!lock.isAvailable)
    }
}

/// Explains PRO-only features, with the in-app purchase under it for a Free account
/// (SubscribeOptions; nothing is linked to buy outside the app here).
struct ProInfoView: View {
    enum Feature {
        case writing, search, stats, photos, templates
    }

    let feature: Feature
    var showsDoneButton = true
    /// In its season, Stats' page names the year's Rewind too: Today's corner leads here for
    /// everyone, and a free account should know there'd be one.
    var rewindYear: Int?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label(title, systemImage: icon)
            } description: {
                Text(message)
            } actions: {
                SubscribeOptions()
            }
            .toolbar {
                if showsDoneButton {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
        // Tall enough for the plans and their terms when there's something to buy.
        .presentationDetents(model.me?.isPro == false && model.me?.sellsInApp == true ? [.large] : [.medium])
    }

    private var icon: String {
        switch feature {
        case .writing: "square.and.pencil"
        case .search: "magnifyingglass"
        case .stats: "chart.bar"
        case .photos: "photo.on.rectangle"
        case .templates: "list.clipboard"
        }
    }

    private var title: String {
        switch feature {
        case .photos: "Photos are a PRO feature"
        case .templates: "Templates are a PRO feature"
        case .writing: "Writing in the app is a PRO feature"
        case .search: "Search is a PRO feature"
        case .stats: rewindYear.map { "\(String($0)) Rewind and Stats are PRO features" } ?? "Stats are a PRO feature"
        }
    }

    private var message: String {
        switch feature {
        case .photos:
            "With Dabble Me PRO you can add up to \(AppModel.maxPhotos) photos to an entry."
        case .templates:
            "With Dabble Me PRO an entry can start from your own questions, or from one of the library's templates."
        case .writing:
            "You can always write for free by replying to your Dabble Me email. Your reply shows up here as an entry."
        case .search:
            "With Dabble Me PRO you can search every entry you've ever written."
        case .stats:
            if let rewindYear {
                "With Dabble Me PRO you get your \(String(rewindYear)) Rewind, a look back on the year you wrote down, along with your streaks, writing days, words and top hashtags."
            } else {
                "With Dabble Me PRO you can see your streaks, writing days, words and top hashtags."
            }
        }
    }
}

/// A Settings row that opens dabble.me (or another site) in the browser: its label, black like the
/// other rows' (a link tints it), and a light grey "opens outside" arrow at the far right.
struct ExternalLinkLabel: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Color.primary)
            Spacer()
            ExternalLinkIcon()
        }
    }
}

struct ExternalLinkIcon: View {
    var body: some View {
        appIcon("slab-external-link")
            .resizable()
            .scaledToFit()
            .frame(width: 14, height: 14)
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}
