import SwiftUI

extension RichText {
    /// An entry's words with its #hashtags as they're read: olive, a little heavier than the words
    /// around them, and without the # in a sentence (`hashtags(in:onOneLine:)`). `linked`, a tap on
    /// one searches for it (handled in-app). Text that's already a link is left alone.
    /// `font`: what the words are set in.
    static func readingHashtags(in text: AttributedString, font: Font, linked: Bool = true) -> AttributedString {
        var result = text
        // From the end, so taking a # out doesn't move the tags still to do.
        for found in hashtags(in: String(text.characters)).reversed() {
            guard let range = Range(found.range, in: result), result[range].link == nil,
                  let url = URL(string: "\(hashtagScheme):\(found.tag)") else { continue }
            if linked { result[range].link = url } else { result[range].foregroundColor = Color("AccentColor") }
            // A tag in bold stays bold.
            if result[range].inlinePresentationIntent?.contains(.stronglyEmphasized) != true {
                result[range].font = font.weight(.medium)
            }
            if found.dropsHash {
                result.removeSubrange(range.lowerBound..<result.index(afterCharacter: range.lowerBound))
            }
        }
        return result
    }
}
