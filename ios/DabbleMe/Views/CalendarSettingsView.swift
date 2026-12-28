import SwiftUI

/// Settings → Calendars: which of the phone's calendars the composer's lightbulb row lists events
/// from. All but subscribed ones to begin with.
struct CalendarSettingsView: View {
    @State private var access = DayCalendar.access
    @State private var calendars: [CalendarChoice] = []
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            // What the calendars are for, before the list of them.
            Section {
                explanation
                    .font(.subheadline)
                    .foregroundStyle(.listNote)
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Color.clear)
                    // In from the card's rounded corner, which cut off the first letter, and in
                    // line with the rows' own text under it.
                    .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 8, trailing: 20))
            }
            switch access {
            case .notAsked:
                Section {
                    Button("Allow Calendar Access") {
                        Task {
                            _ = await DayCalendar.requestAccess()
                            load()
                        }
                    }
                }
            case .denied:
                Section {
                    Text("Allow access to your calendar to see events for the day you're writing about.")
                        .foregroundStyle(.listNote)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            case .allowed:
                if calendars.isEmpty {
                    Section {
                        Text("No calendars on this phone.").foregroundStyle(.listNote)
                    }
                }
                ForEach(accounts, id: \.self) { account in
                    Section {
                        ForEach(calendars.filter { $0.account == account }) { calendar in
                            Toggle(isOn: Binding(get: { calendar.isOn }, set: { on in
                                DayCalendar.setCalendar(calendar.id, on: on)
                                load()
                            })) {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(calendar.color.map { Color(cgColor: $0) } ?? .secondary)
                                        .frame(width: 10, height: 10)
                                        .accessibilityHidden(true)
                                    Text(calendar.title)
                                }
                            }
                        }
                    } header: {
                        if !account.isEmpty { Text(account).listHeading() }
                    }
                }
                // Accounts are the phone's, not the app's: where to add or remove one. (iOS has
                // no link an app may open to that page, so it's spelled out.)
                Section {
                } footer: {
                    Text("To add or remove a calendar account, open the Settings app, then Apps → Calendar → Calendar Accounts.").listNote()
                }
            }
        }
        .paperList()
        // The explanation sits close under the title, not a card's distance below it.
        .contentMargins(.top, 8, for: .scrollContent)
        .slabBackButton()
        .navigationTitle("Calendars")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        // Back from iOS's Settings, where access may have been allowed.
        .onChange(of: scenePhase) { _, phase in if phase == .active { load() } }
    }

    private var explanation: Text {
        Text("When you're writing an entry, the \(inlineIcon("slab-lightbulb", named: "Prompt")) button shows what was on your calendar that day, as a reminder of what happened. Choose which calendars it reads. Events stay on your phone and aren't sent to Dabble Me.")
    }

    private var accounts: [String] {
        var seen = Set<String>()
        return calendars.map(\.account).filter { seen.insert($0).inserted }
    }

    private func load() {
        access = DayCalendar.access
        calendars = DayCalendar.calendars()
    }
}
