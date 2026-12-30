import SwiftUI

/// The composer's dictation pieces, shared with the one-line fields that take it too (a
/// reflection's reply, a question about Stats: `DictatedField`).

/// The row over the bar while speaking. Its own view, reading `Dictation` itself, so the waveform
/// and clock update here without redrawing the whole composer.
struct DictationRow: View {
    let dictation: Dictation
    /// Where Done writes it: "the entry", "your reply".
    var into = "the entry"

    /// While speaking: while recording, an X on the left (drops it), the waveform
    /// with the time so far, and Done on the right (writes it in). Nothing's written until Done:
    /// it's heard in one go, then tidied.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                if dictation.state == .listening {
                    closeButton("Cancel Recording") { dictation.discard() }
                        .accessibilityHint("Drops what you said")
                    DictationWaveform(levels: dictation.levels)
                        .frame(maxWidth: .infinity)
                        .accessibilityElement()
                        .accessibilityLabel("Dictation")
                        .accessibilityValue(dictationState)
                    if let since = dictation.listeningSince {
                        TimelineView(.periodic(from: since, by: 1)) { context in
                            Text(Duration.seconds(context.date.timeIntervalSince(since)).formatted(.time(pattern: .minuteSecond)))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityIdentifier("DictationStatus")
                    }
                    Button { dictation.stop() } label: {
                        Text("Done")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .background(Color.accentColor, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Done")
                    .accessibilityHint("Writes what you said into \(into)")
                } else {
                    // Getting ready or writing it down: just the dots (and, the first time, how
                    // much of the download is in), centered where the waveform sits while recording.
                    Spacer(minLength: 0)
                    TypingDots(size: .small)
                        .accessibilityElement()
                        .accessibilityLabel("Dictation")
                        .accessibilityValue(dictationState)
                    if let progress = dictation.downloadProgress {
                        Text("Downloading \(Int(progress * 100))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            .font(.subheadline)
            .frame(minHeight: 36)
        }
    }

    /// The X on the row's left: drops the recording.
    private func closeButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            appIcon("slab-close")
                .resizable()
                .scaledToFit()
                .frame(width: 14, height: 14)
                .frame(width: 36, height: 36)
                .background(.tint.opacity(0.12), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityLabel(label)
    }

    /// What VoiceOver says it's doing (there's no title on the row).
    private var dictationState: String {
        switch dictation.state {
        case .idle, .preparing: "Getting ready"
        case .listening: "Listening"
        case .writing: "Writing it down"
        }
    }

}

/// The bar's mic. Tapped: starts, or stops and writes it in. Held: records until the finger
/// lifts, then writes it in. A press counts as a hold once it's lasted `holdToTalk`; anything
/// shorter is a tap.
struct DictationMicButton: View {
    let dictation: Dictation
    var label = "Speak Your Entry"
    /// Where it's written: "the entry", "your reply".
    var into = "the entry"
    let start: (_ closingRows: Bool) -> Void
    let closeRows: () -> Void
    static let holdToTalk: Duration = .milliseconds(300)

    /// The finger's on it. Gesture state, so it's let go of even when the touch is cancelled.
    @GestureState private var pressing = false
    @State private var holding = false
    @State private var holdTimer: Task<Void, Never>?

    var body: some View {
        appIcon("slab-microphone")
            .frame(width: 40, height: 36)
            .barIconStyle(isOn: dictation.isActive || pressing)
            .background(dictation.isActive || pressing ? Color("AccentColor").opacity(0.22) : .clear, in: .capsule)
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0).updating($pressing) { _, pressing, _ in pressing = true })
            .onChange(of: pressing) { _, down in down ? pressed() : released() }
            .onDisappear { holdTimer?.cancel() }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(dictation.isActive ? "Stop Listening" : label)
            .accessibilityHint("Records what you say, then writes it into \(into), on your phone")
            .accessibilityAddTraits(dictation.isActive ? .isSelected : [])
            .accessibilityAction { tap() }
    }

    private func pressed() {
        // Already recording: this press stops it, however long it lasts.
        guard !dictation.isActive else { return }
        holdTimer = Task {
            try? await Task.sleep(for: Self.holdToTalk)
            guard !Task.isCancelled, pressing, !dictation.isActive else { return }
            holding = true
            start(false)
        }
    }

    private func released() {
        holdTimer?.cancel()
        holdTimer = nil
        guard holding else { return tap() }
        holding = false
        // Still getting ready (the first download, the microphone prompt): it carries on as a
        // tapped recording, stopped with Done.
        if dictation.state == .listening { dictation.stop() }
        closeRows()
    }

    private func tap() {
        if dictation.isActive { dictation.stop() } else { start(true) }
    }
}

/// Why dictation couldn't listen, as a toast over the bar. Tap to close; it also closes itself.
/// Microphone turned off: a Settings button to turn it on.
struct DictationProblemToast: View {
    let problem: Dictation.Problem
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 12) {
            Text(problem.message)
                .font(.subheadline.weight(.medium))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if problem == .microphoneDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Settings") { openURL(settings); close() }
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture(perform: close)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Close", close)
        .accessibilityIdentifier("DictationProblem")
        .onAppear { AccessibilityNotification.Announcement(problem.message).post() }
        // Closes itself after a few seconds (longer with a Settings button to reach). Keyed to
        // the problem so a new one gets its full time.
        .task(id: problem) {
            try? await Task.sleep(for: .seconds(problem == .microphoneDenied ? 8 : 4))
            if !Task.isCancelled { close() }
        }
    }
}

/// How loud it's been while recording, newest on the right: bars that scroll left as you talk,
/// so it's plain that it's hearing you.
struct DictationWaveform: View {
    let levels: [Double]

    var body: some View {
        GeometryReader { geometry in
            let spacing: CGFloat = 3
            let width: CGFloat = 3
            let count = max(1, Int((geometry.size.width + spacing) / (width + spacing)))
            let shown = Array(levels.suffix(count))
            HStack(alignment: .center, spacing: spacing) {
                Spacer(minLength: 0)
                // Quiet bars before the recording has filled the width.
                ForEach(0..<max(0, count - shown.count), id: \.self) { _ in bar(0) }
                ForEach(Array(shown.enumerated()), id: \.offset) { _, level in bar(level) }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(height: 28)
    }

    private func bar(_ level: Double) -> some View {
        Capsule()
            .fill(.tint)
            .frame(width: 3, height: 3 + 25 * min(1, max(0, level)))
    }
}

/// A sheet's one-line field with the composer's mic beside it: a reflection's reply, a question
/// about Stats. The mic works as the composer's does (tap to start and stop, hold to talk), and
/// what's said is written in at the field's end once it's stopped, never word by word. While
/// recording, the composer's row (X, waveform, Done) sits over the field.
///
/// `field` is the text field; `send(isDictating)` is the send button, which waits while it's
/// recording (Done or the mic writes it in first).
struct DictatedField<Field: View, Send: View>: View {
    @Binding var text: String
    /// "Speak Your Reply".
    let label: String
    /// "your reply".
    let into: String
    @ViewBuilder let field: () -> Field
    @ViewBuilder let send: (_ isDictating: Bool) -> Send

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var dictation = Dictation()
    @State private var recentTags: [String] = []
    @State private var allTags: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if dictation.isActive {
                DictationRow(dictation: dictation, into: into)
                    .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: 8) {
                field()
                if Dictation.isSupported, DictationSettings.isEnabled {
                    DictationMicButton(dictation: dictation, label: label, into: into, start: { _ in start() }, closeRows: {})
                        .frame(height: 40)
                }
                send(dictation.isActive)
            }
        }
        .animation(.easeOut(duration: 0.2), value: dictation.isActive)
        // Why it couldn't listen: a toast just over the field.
        .overlay(alignment: .top) {
            if let problem = dictation.problem {
                DictationProblemToast(problem: problem) { dictation.clearProblem() }
                    .alignmentGuide(.top) { $0[.bottom] + 8 }
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: dictation.problem)
        // A tap in the hand as it starts, and another as it stops (as in the composer).
        .sensoryFeedback(.impact(weight: .medium), trigger: dictation.state) { (_: Dictation.State, now: Dictation.State) in now == .listening }
        .sensoryFeedback(.impact(weight: .light), trigger: dictation.state) { (was: Dictation.State, now: Dictation.State) in was == .listening && now != .listening }
        // Leaving the app mid-recording: what was said is written in. Only on going to the
        // background: the microphone prompt makes the scene inactive while it's asking.
        .onChange(of: scenePhase) { _, phase in if phase == .background { dictation.stop() } }
        // The speech model loaded once the sheet's settled, so a tap records at once.
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            dictation.prewarm()
        }
        .onDisappear { dictation.cancel() }
    }

    private func start() {
        // The writer's hashtags, as names to expect (asked for again once it's said).
        if allTags.isEmpty { Task { allTags = ((try? await model.allHashtags()) ?? []).map(\.tag) } }
        if recentTags.isEmpty { Task { recentTags = (try? await model.recentHashtags()) ?? [] } }
        dictation.start(style: DictationSettings.style,
                        hints: { Dictation.expected(words: DictationSettings.words, recentTags: recentTags, allTags: allTags) },
                        canListen: { true }) { heard in
            text += Dictation.insertion(of: heard, before: text)
        }
    }
}
