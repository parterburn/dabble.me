import BackgroundTasks
import StoreKit
import SwiftUI
import UserNotifications
import WidgetKit

@main
struct DabbleMeApp: App {
    @UIApplicationDelegateAdaptor(QuickActionAppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        #if DEBUG
        // Automation (UI tests, screenshots) can skip the web sign-in sheet:
        //   -DabbleDebugAccessToken <token from `rails ios:demo_account`>
        if let token = UserDefaults.standard.string(forKey: "DabbleDebugAccessToken"), !token.isEmpty {
            KeychainStore.save(OAuthTokens(accessToken: token, refreshToken: nil, expiresAt: nil))
        }
        // -DabbleDebugForgetRewindTap YES: Today's Rewind card shows again (UI tests).
        if UserDefaults.standard.bool(forKey: "DabbleDebugForgetRewindTap") {
            for key in ["today.rewindTapped", "today.rewindOpened"] { UserDefaults.standard.removeObject(forKey: key) }
        }
        // -DabbleDebugSignedOut YES starts signed out (the welcome screens).
        if UserDefaults.standard.bool(forKey: "DabbleDebugSignedOut") { KeychainStore.delete() }
        #endif
        // The Entry Text Size chosen on the old scale, carried to the new one (before any view reads it).
        ReadingTextSize.migrateStoredSize()
        // After an update the New Entry control is drawn afresh: iOS keeps what it drew last,
        // which for a changed icon is the old one.
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        if UserDefaults.standard.string(forKey: "controls.build") != build {
            ControlCenter.shared.reloadAllControls()
            UserDefaults.standard.set(build, forKey: "controls.build")
        }
        // A pull to refresh shows the app's own dots (`refreshDots`), not iOS's spinner as well.
        UIRefreshControl.appearance().tintColor = .clear
        let model = AppModel()
        _model = State(initialValue: model)
        NotificationRouter.shared.model = model
        QuickActionRouter.shared.model = model
        SiriBridge.model = model
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        // Now and then while the app's closed: the daily reminders are built again, so an entry
        // written since (by email, say) can be the one a later day looks back on.
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await model.refreshRemindersInBackground()
        }
    }
}

/// iOS decides when (and whether) this runs; it's asked for again each time the app goes into the
/// background and each time it has run.
@MainActor
enum BackgroundRefresh {
    static let identifier = "me.dabble.ios.reminders"

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        // Sooner with entries still to be sent.
        request.earliestBeginDate = Date(timeIntervalSinceNow: UnsentEntries.shared.items.isEmpty ? 6 * 60 * 60 : 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppTheme.storageKey) private var theme = AppTheme.system
    /// The typing animation, once per launch, when signed in (the welcome screen has its own).
    @State private var showsSplash = true
    /// Just unlocked, with the app not yet back in front (Face ID's own sheet is still going
    /// away) or the journal not yet loaded: the lock screen's wordmark stays where it was typed
    /// until both are, so the logo is simply held a little longer. (Without it the privacy
    /// cover's "me" mark flashed up after the lock screen like a second splash.)
    @State private var holdsWordmark = false

    var body: some View {
        Group {
            #if DEBUG
            // UI tests: -DabbleDebugPhotoURL <url> shows a single entry photo (viewer + menu checks).
            if let raw = UserDefaults.standard.string(forKey: "DabbleDebugPhotoURL"), let url = URL(string: raw) {
                // From three years ago, so sharing it makes a "3 years ago" card.
                let day = Calendar.current.date(byAdding: .year, value: -3, to: .now).map { JournalDay(localDate: $0) }
                ScrollView { EntryPhoto(url: url, isProcessing: false, day: day).padding() }
            } else if let words = UserDefaults.standard.string(forKey: "DabbleDebugReflection") {
                // Screenshots: -DabbleDebugReflection "<an entry's words>" shows its Reflection's sheet
                // with a stand-in reply, where there's no Apple Intelligence.
                Color("Paper").ignoresSafeArea().sheet(isPresented: .constant(true)) {
                    ReflectionSheet(reflection: EntryReflection(date: "Wednesday, Jun 10, 2026 · 6 months ago", entryText: words,
                                                                text: CrisisSupport.withoutReflection))
                }
            } else {
                content
            }
            #else
            content
            #endif
        }
        .preferredColorScheme(theme.colorScheme)
        .onOpenURL { url in
            // From the widget: me.dabble.app:/today (Today at its top: the date side, and
            // today's own entry on the right), or, from its right side, :/today/entry/<id> and
            // :/today/lookback (Today, scrolled to what it shows).
            // :/entry/<id>, :/write and :/today/edit are what older builds' widgets opened.
            // (Sign-in callbacks never get here; the web sign-in session handles them.)
            // A dabble.me link tapped elsewhere on the phone (a universal link). One the app has
            // no page for goes back to the browser; one that arrives signed out, or before the
            // journal has loaded, is kept and followed after.
            if url.scheme == "https" {
                if let link = AppLink(url) { model.open(link) } else { UIApplication.shared.open(url) }
                return
            }
            guard model.isSignedIn, url.scheme == "me.dabble.app" else { return }
            #if DEBUG
            // UI tests can't shake the simulator: me.dabble.app:/shake does the same.
            if url.path == "/shake" {
                if ShakeSetting.isOn { NotificationCenter.default.post(name: .deviceDidShake, object: nil) }
                return
            }
            #endif
            if url.path.hasPrefix("/entry/"), let id = Int(url.lastPathComponent) {
                model.selectedTab = .journal
                model.openEntryRequest = id
                return
            }
            model.selectedTab = .today
            if let focus = TodayFocus(url) {
                model.todayRootRequest += 1 // its own page, whatever entry was left open over it
                model.todayFocusRequest = focus
            }
            if url.path == "/write" { model.requestNewEntry() }
            if url.path == "/today/edit" { model.editTodayRequest = true }
        }
        .task(id: model.isSignedIn) {
            if model.isSignedIn, !model.hasLoaded { await model.refresh() }
        }
        // A Home Screen quick action that launched the app waits until it has loaded.
        .onChange(of: model.hasLoaded, initial: true) { _, loaded in
            if loaded {
                QuickActionRouter.shared.performPending()
                model.openPendingLink()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NewEntryControlRequest.notification)) { _ in openRequestedNewEntry() }
        // Midnight, or the phone moved to another time zone (a trip): Today's date moves with it.
        // (In the background, the foreground refresh below picks it up instead.)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            guard scenePhase == .active, model.isSignedIn, model.hasLoaded else { return }
            Task { await model.refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                model.lock.didEnterBackground()
                if model.isSignedIn { BackgroundRefresh.schedule() }
            case .active:
                model.lock.willEnterForeground()
                // The New Entry control (or shortcut) brought the app forward. Looked for again
                // in a moment: its word can arrive just after the app does.
                openRequestedNewEntry()
                Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    openRequestedNewEntry()
                }
                // Pick up entries that arrived by email while the app was in the background.
                if model.isSignedIn, model.hasLoaded {
                    UnsentEntries.shared.sendSoon()
                    Task { await model.refresh() }
                }
            default:
                break
            }
        }
        .overlay {
            if model.isSignedIn, model.lock.isEnabled {
                if model.lock.isLocked || holdsWordmark {
                    // (One view for both, so the wordmark goes on typing through the unlock.)
                    LockScreen(isHeld: !model.lock.isLocked)
                        .transition(.opacity)
                } else if scenePhase != .active {
                    PrivacyCover() // hides the journal in the app switcher
                }
            }
        }
        .onChange(of: model.lock.isLocked) { _, locked in
            guard !locked else { holdsWordmark = false; return }
            // Unlocking happens while Face ID has the app inactive; it's active a moment later.
            holdsWordmark = true
            releaseWordmark(active: scenePhase == .active, loaded: model.hasLoaded)
            // Never for long: a journal that won't load says so on its own page.
            Task {
                try? await Task.sleep(for: .seconds(2))
                releaseWordmark(active: true, loaded: true)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Gone to the background after all: the privacy cover's job again.
            if phase == .background { holdsWordmark = false }
            releaseWordmark(active: phase == .active, loaded: model.hasLoaded)
        }
        .onChange(of: model.hasLoaded) { _, loaded in
            releaseWordmark(active: scenePhase == .active, loaded: loaded)
        }
        .overlay {
            // With the lock on, the lock screen types the wordmark instead.
            if showsSplash, model.isSignedIn, !model.lock.isEnabled {
                SplashView(isReady: model.hasLoaded) {
                    withAnimation(.easeOut(duration: 0.35)) { showsSplash = false }
                }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isSignedIn {
            MainTabs()
        } else {
            SignInView()
        }
    }

    /// Lets go of the wordmark held after an unlock, once the app is in front with its journal.
    private func releaseWordmark(active: Bool, loaded: Bool) {
        guard holdsWordmark, active, loaded else { return }
        withAnimation(.easeOut(duration: 0.35)) { holdsWordmark = false }
    }

    /// New Entry, asked for from the control or a shortcut: the composer, by the morning rule
    /// (kept until the app has signed in and loaded, like a link).
    private func openRequestedNewEntry() {
        if NewEntryControlRequest.take() { model.open(.newEntry) }
    }
}

/// A year's Rewind opened by a link.
struct LinkedRewind: Identifiable, Equatable {
    let year: Int
    var id: Int { year }
}

/// What a link's Rewind waits on: asked for, and the app in front and unlocked.
private struct RewindTurn: Equatable {
    let year: Int?
    let mayShow: Bool
}

/// The Rewind a dabble.me/rewind link asked for, over everything (a free account's is the teaser,
/// as from Today's card).
private struct LinkedRewindCover: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    /// Held until the app is in front and unlocked: it would cover the lock screen.
    private var mayShow: Bool { scenePhase == .active && !model.lock.isLocked }

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .fullScreenCover(item: $model.linkedRewind) { linked in
                if model.me?.isPro == true { RewindView(year: linked.year) } else { RewindTeaser(year: linked.year) }
            }
            .task(id: RewindTurn(year: model.rewindRequest, mayShow: mayShow)) { await show() }
    }

    private func show() async {
        guard model.rewindRequest != nil, mayShow else { return }
        // A sheet on its way out gets a moment. One that stays (an entry being written) isn't
        // interrupted: Stats is waiting under it. The link stays until Rewind can open.
        while let year = model.rewindRequest {
            // (Coming to the front can lock the app a beat later: this task is then cancelled.)
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            if !UIWindow.isShowingSomethingOverApp {
                model.linkedRewind = LinkedRewind(year: year)
                model.rewindRequest = nil
                return
            }
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(\.requestReview) private var requestReview
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// On a phone the tab bar is icons alone (they say enough). A wide window keeps the names:
    /// iPad's tab bar at the top shows names, not icons.
    private var iconOnlyTabs: Bool { sizeClass == .compact }

    /// New was held (for a template), so the tap that ends the hold does nothing more.
    @State private var heldNew = false
    /// New tapped by someone who can't write in the app.
    @State private var showsWritingInfo = false
    /// Counts taps on New. Read by the body, so iOS is told again which tab is selected: New isn't.
    @State private var newTaps = 0
    private var showsNewTab: Bool { NewTab.isShown(in: sizeClass) }

    var body: some View {
        @Bindable var model = model
        // No `.search` role: it pins Search to the far right, and Settings belongs there.
        // Tapping the Search tab again focuses its search field.
        let selection = Binding<AppModel.Tab>(
            get: { model.selectedTab },
            set: { tab in
                if tab == .new {
                    newTaps += 1
                    newTapped()
                    return
                }
                if tab == .search, model.selectedTab == .search { model.searchFocusRequest += 1 }
                if tab == .journal, model.selectedTab == .journal { model.journalTopRequest += 1 }
                if tab == .today { model.todayTabTaps += 1 }
                model.selectedTab = tab
            }
        )
        let _ = newTaps
        TabView(selection: selection) {
            Tab(value: AppModel.Tab.today) { TodayView().tabBarClearance() } label: {
                TabLabel(name: "Today", image: tabIcon("slab-calendar", .today), iconOnly: iconOnlyTabs)
            }
            Tab(value: AppModel.Tab.journal) { JournalView().tabBarClearance() } label: {
                TabLabel(name: "Journal", image: tabIcon("slab-book", .journal), iconOnly: iconOnlyTabs)
            }
            Tab(value: AppModel.Tab.search) { SearchView().tabBarClearance() } label: {
                TabLabel(name: "Search", image: tabIcon("slab-search", .search), iconOnly: iconOnlyTabs)
            }
            Tab(value: AppModel.Tab.settings) { SettingsView().tabBarClearance() } label: {
                TabLabel(name: "Settings", image: tabIcon("slab-gear", .settings), iconOnly: iconOnlyTabs)
            }
            Tab(value: AppModel.Tab.new, role: NewTab.role) { Color.clear } label: {
                Image(uiImage: NewTab.icon).accessibilityLabel("New Entry")
            }
            .hidden(!showsNewTab)
        }
        .shrinksTabBar(showsNewTab)
        .background { NewTabHold(isOn: showsNewTab, row: model.tabBarRow, opens: model.tabBarOpens, tapped: { newTapped() }, changed: { newHeld($0) }, currentTapped: { model.currentTabTaps += 1 }) }
        .sheet(isPresented: $showsWritingInfo) { ProInfoView(feature: .writing) }
        .sheet(isPresented: $model.showsRandomEntry) { RandomEntrySheet() }
        // Once written, the entry opens in full: on Today if that's where it was started,
        // otherwise in the Journal.
        .sheet(item: $model.composingDay) { picked in
            NewEntryComposer(model: model, day: picked.day, withTemplate: picked.withTemplate) { entry in
                if model.selectedTab == .today {
                    model.todayEntryRequest = entry.id
                } else {
                    model.selectedTab = .journal
                    model.openEntryOver = picked.over
                    model.openEntryRequest = entry.id
                }
            }
        }
        // A day picked there: its sheet, or the composer, once the calendar has closed.
        .sheet(isPresented: $model.showsDayPicker, onDismiss: { model.finishDayPicker() }) { DayPickerSheet() }
        // Add a passkey (PasskeyPrompt says when): after the splash, and never over anything else.
        .sheet(isPresented: $model.showsPasskeyPrompt, onDismiss: { model.passkeyPromptClosed() }) { PasskeyPromptSheet() }
        .task(id: model.passkeyPromptPending) {
            guard model.passkeyPromptPending else { return }
            for _ in 0..<30 {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, model.passkeyPromptPending else { return }
                let busy = model.lock.isLocked || UIWindow.isShowingSomethingOverApp || model.composeRequest
                if !busy {
                    model.passkeyPromptPending = false
                    model.showsPasskeyPrompt = true
                    return
                }
            }
            // Busy the whole time: not this launch.
            model.passkeyPromptPending = false
        }
        .modifier(LinkedRewindCover())
        .modifier(UnsentEntrySheets())
        // Ask for a rating (ReviewPrompt says when): once the composer has closed, over the entry
        // just written, and never over anything else.
        .task(id: model.reviewPromptPending) {
            guard model.reviewPromptPending else { return }
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, model.reviewPromptPending else { return }
                // In the background (or switching away), iOS can't show it: not counted as asked.
                let busy = UIApplication.shared.applicationState != .active || model.lock.isLocked
                    || UIWindow.isShowingSomethingOverApp || model.showsPasskeyPrompt
                if !busy {
                    let inTestFlight = model.reviewPromptAsked()
                    requestReview()
                    // Said in a notice, not an alert: an alert set in the same moment as a tap that
                    // opens a sheet left neither showing, and the tab's sheets dead after it.
                    if inTestFlight {
                        model.notice = "This is where iOS would ask you to rate Dabble Me. TestFlight never shows that prompt."
                    }
                    return
                }
            }
            // Busy (or away) the whole time: not this entry.
            ReviewPrompt.log.info("Review prompt skipped: the app was busy or in the background")
            model.reviewPromptPending = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in
            // The open sheet picks another itself; otherwise show one. Not while locked, and not
            // over anything else that's up (a reflection, writing or editing, any sheet).
            guard !model.showsRandomEntry, !model.lock.isLocked, !UIWindow.isShowingSomethingOverApp else { return }
            Task {
                // Right after launch the journal may still be loading.
                for _ in 0..<20 where !model.hasLoaded { try? await Task.sleep(for: .milliseconds(250)) }
                guard model.hasLoaded, !model.months.isEmpty else { return }
                model.showsRandomEntry = true
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            if let tag = RichText.hashtag(from: url) {
                model.search(hashtag: tag)
                return .handled
            }
            return WebLinks.open(url)
        })
    }

    /// The writer's templates (Settings → Entry Templates), if they can write in the app.
    private var templates: [SavedTemplate] {
        model.me?.canWrite == true ? EntryTemplate.offered : []
    }

    private func newTapped() {
        if heldNew { heldNew = false } else { startNewEntry() }
    }

    /// New held: one template starts the entry, several are offered. Without any, a hold is a tap.
    /// `new` is what was held (nil once the finger lifts): the templates open over it.
    private func newHeld(_ new: NewTab.Place?) {
        guard let new else {
            // The tap that ends the hold comes about now, if it comes.
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                heldNew = false
            }
            return
        }
        let templates = templates
        guard !templates.isEmpty else { return }
        heldNew = true
        HoldHaptic.play()
        if templates.count == 1 {
            write(with: templates[0])
        } else {
            new.offer(templates.map { template in (template.name, { write(with: template) }) }, title: "Start from a Template")
        }
    }

    private func write(with template: SavedTemplate) {
        EntryTemplate.markUsed(template)
        startNewEntry(withTemplate: true)
    }

    /// A new entry for today. The Journal opens its own composer, so that the entry then opens
    /// over the view that's showing.
    private func startNewEntry(withTemplate: Bool = false) {
        // (Not known yet, say offline: the composer, which keeps a draft.)
        guard model.me?.canWrite != false else { showsWritingInfo = true; return }
        if model.selectedTab == .journal {
            model.journalComposeRequest = withTemplate
        } else {
            model.composingDay = StatsDay(day: model.today?.day ?? JournalDay(localDate: .now), withTemplate: withTemplate)
        }
    }

    /// The selected tab shows the filled version of its icon.
    private func tabIcon(_ name: String, _ tab: AppModel.Tab) -> String {
        model.selectedTab == tab ? name + "-full" : name
    }
}

/// A tab's label: its icon alone, or its icon and name. Alone, the icon still carries the name
/// for VoiceOver (and UI tests find the tab by it).
struct TabLabel: View {
    let name: String
    let image: String
    let iconOnly: Bool

    var body: some View {
        if iconOnly {
            Image(image).accessibilityLabel(name)
        } else {
            Label(name, image: image)
        }
    }
}

extension View {
    /// Room at the bottom of a tab's scrolling content, so its last lines clear the floating tab bar.
    func tabBarClearance() -> some View {
        contentMargins(.bottom, 24, for: .scrollContent)
    }
}
