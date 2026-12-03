import UIKit

/// On a Mac, an iPad app is drawn at 77% of its size, so text that reads well on an iPad is
/// small there (17-point body text comes out about 13 points), and the Entry Text Size's
/// largest stop barely helps. So on a Mac the whole app's text is set two Dynamic Type sizes
/// larger than the system's (body 21 points, about 16 on the screen): SwiftUI's text styles,
/// `@ScaledMetric` sizes (entries' body size among them) and UIKit text that follows the
/// content size all grow together. iPhones and iPads are untouched.
enum MacTextSize {
    /// How many Dynamic Type sizes larger the app's text is on a Mac.
    static let steps = 2

    static var isActive: Bool { ProcessInfo.processInfo.isiOSAppOnMac }

    /// Every content size category, smallest to largest.
    static let categories: [UIContentSizeCategory] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
    ]

    /// `category`, `steps` sizes larger (no larger than the largest). An unknown one counts as
    /// the default (Large).
    static func boosted(_ category: UIContentSizeCategory, by steps: Int = steps) -> UIContentSizeCategory {
        let index = categories.firstIndex(of: category) ?? categories.firstIndex(of: .large)!
        return categories[min(index + steps, categories.count - 1)]
    }

    /// The size the app's text is set at on a Mac, once a window has connected (nil elsewhere).
    /// (Kept here so text made outside a view, like the editor's font, can read it off the main
    /// actor: it's only written on the main thread, as a window connects.)
    nonisolated(unsafe) private(set) static var category: UIContentSizeCategory?

    /// Sets a window scene's text size (on a Mac only): everything in it, sheets included,
    /// takes it from the scene's traits.
    @MainActor
    static func apply(to scene: UIWindowScene) {
        guard isActive else { return }
        let boostedCategory = boosted(UIApplication.shared.preferredContentSizeCategory)
        category = boostedCategory
        scene.traitOverrides.preferredContentSizeCategory = boostedCategory
    }

    /// `UIFont.preferredFont(forTextStyle:)` at the app's text size. (Without traits, UIKit
    /// gives the system's size and misses the Mac's boost.)
    static func preferredFont(forTextStyle style: UIFont.TextStyle) -> UIFont {
        guard let category else { return UIFont.preferredFont(forTextStyle: style) }
        return UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
    }
}
