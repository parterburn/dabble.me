import StoreKit
import SwiftUI

/// On Today while Stripe is still retrying a PRO renewal bought on dabble.me (`Me.failedPayment`),
/// until it's paid or PRO ends. It can't be dismissed, since PRO ends if nothing is done.
///
/// The way to pay is a page on the web, which App Review allows an app to link to only on the
/// US App Store (guideline 3.1.1(a)): elsewhere the card says what happened and links nowhere.
struct FailedPaymentBanner: View {
    let failure: Me.FailedPayment
    @Environment(\.openURL) private var openURL
    /// The App Store this phone buys from ("USA"); nil until it's known, and then there's no link.
    @State private var storefront: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            appIcon("slab-triangle-exclamation")
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .foregroundStyle(.tint)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text(failure.notice)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("FailedPaymentNotice")
                if Self.showsLink(storefront: storefront) {
                    Button { openURL(failure.url) } label: {
                        HStack(spacing: 6) {
                            Text("Update your payment method")
                                .fontWeight(.medium)
                                .multilineTextAlignment(.leading)
                            appIcon("slab-external-link")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 12, height: 12)
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.tint)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain) // only the link takes the tap, not the whole row
                    .accessibilityHint("Opens in your browser")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color("Paper"), in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary))
        .task { storefront = await Self.currentStorefront() }
    }

    static func showsLink(storefront: String?) -> Bool { storefront == "USA" }

    private static func currentStorefront() async -> String? {
        #if DEBUG
        // Screenshots: -DabbleDebugStorefront GBR stands in for another country's App Store.
        if let country = UserDefaults.standard.string(forKey: "DabbleDebugStorefront") { return country }
        #endif
        return await Storefront.current?.countryCode
    }
}
