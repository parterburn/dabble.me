import SwiftUI

/// Settings → Theme: the app's theme (light, dark or automatic), and how entries read everywhere (the timeline,
/// previews, an open entry and the editor): a text size slider over a live preview, like
/// Twitter's, and a serif or sans-serif font.
struct AccessibilitySettingsView: View {
    @AppStorage(ReadingTextSize.storageKey) private var textSize = ReadingTextSize.standard
    @AppStorage(ReadingFontStyle.storageKey) private var fontStyle = ReadingFontStyle.serif
    @AppStorage(AppTheme.storageKey) private var theme = AppTheme.system
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17

    /// The slider's position: one stop per size.
    private var sizeStop: Binding<Double> {
        Binding(get: { Double(textSize.rawValue) },
                set: { textSize = ReadingTextSize(rawValue: Int($0.rounded())) ?? .standard })
    }

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $theme) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.label).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Theme")
            } header: {
                Text("Theme").listHeading()
            } footer: {
                Text("Auto follows your iPhone's Light or Dark Mode.").listNote()
            }

            Section {
                preview
                HStack(spacing: 14) {
                    Text("Aa").font(.system(size: 15, design: fontStyle.design))
                    Slider(value: sizeStop, in: 0...Double(ReadingTextSize.allCases.count - 1), step: 1)
                        .accessibilityLabel("Entry Text Size")
                        .accessibilityValue(textSize.label)
                    Text("Aa").font(.system(size: 24, design: fontStyle.design))
                }
                .accessibilityElement(children: .contain)
                Picker("Entry Font", selection: $fontStyle) {
                    ForEach(ReadingFontStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Entry Font")
            } header: {
                Text("Entry Text").listHeading()
            } footer: {
                Text("For your entries everywhere: the Journal, previews, an open entry and the editor. Text also follows your iPhone's text size.").listNote()
            }

        }
        .paperList()
        .slabBackButton()
        .navigationTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: textSize)
    }

    /// A made-up entry, set the way entries will read.
    private var preview: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Text("SUN")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("8")
                    .font(.title2.weight(.semibold))
            }
            .frame(width: 42)
            let font = Font.system(size: bodySize * textSize.scale, design: fontStyle.design)
            Text(RichText.readingHashtags(in: AttributedString("How was your day? A little preview of how entries will read: words, lists and #hashtags."),
                                          font: font, linked: false))
                .font(font)
                .lineSpacing(textSize.lineSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .animation(.snappy(duration: 0.2), value: textSize)
        .accessibilityHidden(true)
    }
}
