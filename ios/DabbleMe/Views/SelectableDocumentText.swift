import SwiftUI
import UIKit

/// An open entry's formatted text in a read-only text view, so a selection can run across
/// paragraphs and list items. (SwiftUI selects within one `Text` at a time, and formatted
/// entries are a `Text` per paragraph.) #hashtags and links stay tappable; holding a #hashtag
/// offers Search and, where `dateHashtag` is set, Add Date (or Edit Date).
struct SelectableDocumentText: UIViewRepresentable {
    let blocks: [DocumentBlock]
    let fontSize: CGFloat
    let design: UIFontDescriptor.SystemDesign
    let lineSpacing: CGFloat
    @Environment(\.openURL) private var openURL
    @Environment(\.dateHashtag) private var dateHashtag

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.dataDetectorTypes = [.link] // web addresses written into the entry
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = false
        view.linkTextAttributes = [.foregroundColor: UIColor(named: "AccentColor") ?? .tintColor]
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.openURL = openURL
        context.coordinator.dateHashtag = dateHashtag
        let text = attributedText
        if !(view.attributedText?.isEqual(to: text) ?? false) { view.attributedText = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.window?.windowScene?.screen.bounds.width ?? 390
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private var attributedText: NSAttributedString {
        let base = UIFont.systemFont(ofSize: fontSize)
        let font = base.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: fontSize) } ?? base
        let text = NSMutableAttributedString(attributedString: RichText.attributedString(
            from: blocks, style: RichText.Style(baseFont: font, textColor: .label)))
        let whole = NSRange(location: 0, length: text.length)
        // Line spacing on top of each paragraph's own style (list items keep their hanging indent).
        text.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            style.lineSpacing = lineSpacing
            text.addAttribute(.paragraphStyle, value: style, range: range)
        }
        // #hashtags search, and look, like everywhere else (`RichText.readingHashtags`). From the
        // end, so taking a # out doesn't move the tags still to do.
        let medium = UIFont.systemFont(ofSize: fontSize, weight: .medium)
        let tagFont = medium.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: fontSize) } ?? medium
        for found in RichText.hashtags(in: text.string).reversed() {
            guard text.attribute(.link, at: found.range.location, effectiveRange: nil) == nil,
                  let url = URL(string: "\(RichText.hashtagScheme):\(found.tag)") else { continue }
            text.addAttribute(.link, value: url, range: found.range)
            // A tag in bold stays bold, and one in italics leans.
            if let current = text.attribute(.font, at: found.range.location, effectiveRange: nil) as? UIFont, !current.isBold {
                let italic = current.isItalic ? tagFont.fontDescriptor.withSymbolicTraits(.traitItalic) : nil
                text.addAttribute(.font, value: italic.map { UIFont(descriptor: $0, size: fontSize) } ?? tagFont, range: found.range)
            }
            if found.dropsHash { text.deleteCharacters(in: NSRange(location: found.range.location, length: 1)) }
        }
        return text
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var openURL: OpenURLAction?
        var dateHashtag: DateHashtagAction?

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content, let openURL else { return defaultAction }
            return UIAction { _ in openURL(url) }
        }

        /// A held #hashtag: Search, and Add Date (Edit Date when the entry shows it dated), in
        /// place of iOS's link menu (Open Link, Share…, which mean nothing for a tag). Other
        /// links keep theirs.
        func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
            guard case .link(let url) = textItem.content, let tag = RichText.hashtag(from: url) else {
                return .init(preview: .default, menu: defaultMenu)
            }
            var actions = [UIAction(title: "Search #\(tag)", image: appUIIcon("slab-search")) { [weak self] _ in self?.openURL?(url) }]
            if let dateHashtag {
                actions.append(UIAction(title: dateHashtag.title(for: tag), image: appUIIcon("slab-calendar")) { _ in
                    dateHashtag.open(tag)
                })
            }
            return .init(menu: UIMenu(children: actions))
        }
    }
}
