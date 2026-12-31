import SwiftUI

/// The crisis line shown in a Reflection when the entry (or a reply in its chat) suggests the
/// writer may be thinking about suicide or hurting themselves. The phrases and numbers are the
/// website's too: config/crisis_support.json, built into the app.
///
/// All of it happens on the device. Never log, save, count or send that an entry matched.
struct CrisisSupport: Decodable {
    struct Helpline: Decodable, Equatable {
        let countries: [String]
        let name: String
        let free: Bool
        let how: String
        let call: String
        let text: String?
        let chat: URL?
        let emergency: String
        let elsewhere: String
    }

    /// Every country's helplines, for where we don't list one.
    let directory: URL
    let helplines: [Helpline]
    let phrases: [String]

    static let shared: CrisisSupport = {
        // Built into the app, and read by its tests: a missing or broken file never ships.
        let url = Bundle.main.url(forResource: "crisis_support", withExtension: "json")!
        return try! JSONDecoder().decode(CrisisSupport.self, from: Data(contentsOf: url))
    }()

    private static let expressions = shared.phrases.map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    /// Whether the words have one of the phrases, however the model answers them.
    static func isSuggested(by words: String) -> Bool {
        let words = words.replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let all = NSRange(words.startIndex..., in: words)
        return expressions.contains { $0.firstMatch(in: words, range: all) != nil }
    }

    /// The line for the country the device is set to; nil where we don't list one.
    static func helpline(in region: String? = Locale.current.region?.identifier) -> Helpline? {
        guard let region else { return nil }
        return shared.helplines.first { $0.countries.contains(region) }
    }

    /// In place of a reflection, when Apple Intelligence won't write one for such an entry.
    static let withoutReflection = "Thank you for writing this down. It sounds like a lot to carry, and it deserves a real person who can listen."
}

/// The same words as the website's (CrisisSupportHelper): change both.
struct CrisisSupportCard: View {
    var helpline = CrisisSupport.helpline()
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("If you or someone you know is having a difficult time, \(helpline?.free == false ? "support" : "free support") is available.")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(helpline?.how ?? "Many countries have a helpline you can call, text or chat with.")
                .font(.subheadline)
            // Side by side, or one over the other when the words are large.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { ways }
                VStack(alignment: .leading, spacing: 8) { ways }
            }
            .buttonBorderShape(.capsule)
            VStack(alignment: .leading, spacing: 6) {
                Text("In immediate danger, call \(helpline?.emergency ?? "your local emergency number").")
                if let helpline {
                    Text(.init("\(helpline.elsewhere) [Find a helpline in your country](\(CrisisSupport.shared.directory.absoluteString))."))
                }
                Text("Support comes from \(helpline?.name ?? "independent helplines"), not Dabble Me. We keep no record of showing you this.")
            }
            .font(.footnote)
            .foregroundStyle(.wellText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .well()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("CrisisSupport")
    }

    @ViewBuilder private var ways: some View {
        if let helpline {
            Button("Call \(helpline.call)") { open("tel:", helpline.call) }
                .filledButtonStyle()
            if let text = helpline.text {
                Button("Text \(text)") { open("sms:", text) }
                    .buttonStyle(.bordered)
            }
            if let chat = helpline.chat {
                Button("Chat") { openURL(chat) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Chat online")
            }
        } else {
            Button("Find a Helpline") { openURL(CrisisSupport.shared.directory) }
                .filledButtonStyle()
        }
    }

    private func open(_ scheme: String, _ number: String) {
        if let url = URL(string: scheme + number.filter(\.isNumber)) { openURL(url) }
    }
}
