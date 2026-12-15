import StoreKit
import SwiftUI

/// The in-app purchase of Dabble Me PRO: the two plans and Lifetime, Restore Purchases, and the
/// terms Apple asks for (guideline 3.1.2: what it costs and how often, that it renews, that
/// Lifetime is paid once, and links to the Terms of Use and Privacy Policy). Shown only to a Free account the server can sell to; an
/// account that's PRO already, or whose Apple Account pays for another Dabble Me account,
/// gets no purchase buttons.
struct SubscribeOptions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.purchase) private var purchase

    var body: some View {
        let store = model.subscriptions
        if let me = model.me, !me.isPro, me.sellsInApp {
            VStack(spacing: 12) {
                if store.belongsToOtherAccount {
                    Text("This Apple Account already pays for Dabble Me PRO on a different Dabble Me account. Sign in to that account to use it.")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                } else if store.products.isEmpty {
                    if store.productsFailed {
                        Text("The App Store isn't available right now. Try again in a moment.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                } else {
                    ProFeatureList()
                    ForEach(store.subscriptionProducts, id: \.id) { product in
                        planButton(product, store: store)
                    }
                    if let lifetime = store.lifetimeProduct {
                        LifetimeButton(product: lifetime, prominent: false)
                    }
                }
                if let message = store.message {
                    Text(message)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 2) {
                    Button("Restore Purchases") {
                        Task { await store.restore() }
                    }
                    .font(.subheadline)
                    // The password prompt is Apple's own (AppStore.sync), not Dabble Me's.
                    Text("Apple may ask you to sign in to your Apple Account.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                // App Review read this cut off in a List row ("until you canc…", 1.2 (159)): it
                // must always show in full, so it takes the height it needs.
                Text(Self.renewalTerms(hasFreeTrial: !store.freeTrials.isEmpty, hasLifetime: store.lifetimeProduct != nil))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 16) {
                    Link("Terms of Use", destination: AppConfig.webURL("terms"))
                    Link("Privacy Policy", destination: AppConfig.webURL("privacy"))
                }
                .font(.caption)
            }
            // Inside a List row (Settings → Plan) every default-style button and link in the row
            // would answer a tap anywhere in it, so a tap on Restore Purchases opened the Privacy
            // Policy. Borderless buttons take only their own taps; the plan buttons keep their style.
            .buttonStyle(.borderless)
            .disabled(store.isWorking)
            .overlay {
                if store.isWorking { ProgressView() }
            }
            .task {
                await store.loadProducts()
                await store.checkEntitlements()
            }
        }
    }

    /// The auto-renewal terms under the plans (guideline 3.1.2): what's charged, when, that it
    /// renews, and how to cancel.
    /// With Lifetime on offer, says too that it's paid once and never renews.
    static func renewalTerms(hasFreeTrial: Bool, hasLifetime: Bool = false) -> String {
        let charge = hasFreeTrial
            ? "Payment is charged to your Apple Account when a free trial ends, or when you buy if you're not eligible for one."
            : "Payment is charged to your Apple Account when you buy."
        let renewal = charge + " Your subscription renews automatically at the same price for the same length (a month or a year) unless you cancel at least 24 hours before the end of the current period. Manage or cancel it any time in Settings → your name → Subscriptions."
        return hasLifetime ? renewal + " " + LifetimeButton.terms : renewal
    }

    private func planButton(_ product: Product, store: SubscriptionStore) -> some View {
        let yearly = product.id == SubscriptionStore.yearlyID
        let trial = store.freeTrials[product.id]
        let length = product.subscriptionLength
        return Button {
            Task { await store.buy(product, with: purchase) }
        } label: {
            VStack(spacing: 2) {
                Text(product.displayName).font(.headline)
                // Title, length and price, each spelled out (guideline 3.1.2(c)); the price after
                // a trial as clear as the trial.
                Text(trial.map { "\($0), then \(product.pricePerPeriod)" } ?? product.pricePerPeriod)
                    .font(.subheadline)
                if let length {
                    Text("\(length) subscription, renews automatically")
                        .font(.caption)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .tint(yearly ? Color.accentColor : Color.secondary)
        .accessibilityLabel([product.displayName, trial, product.pricePerPeriod, length.map { "\($0) subscription, renews automatically" }].compactMap { $0 }.joined(separator: ", "))
    }
}

/// PRO Lifetime's button: the one-time price, said plainly to be paid once (guideline 3.1.2(c)).
struct LifetimeButton: View {
    let product: Product
    /// The olive style when it's the only thing on offer (a subscriber switching to Lifetime).
    var prominent = true
    @Environment(AppModel.self) private var model
    @Environment(\.purchase) private var purchase

    /// Lifetime's terms, under the buttons.
    static let terms = "PRO Lifetime is a one-time purchase charged to your Apple Account when you buy. It never renews and is not a subscription."

    var body: some View {
        Button {
            Task { await model.subscriptions.buy(product, with: purchase) }
        } label: {
            VStack(spacing: 2) {
                Text(product.displayName).font(.headline)
                Text("\(product.displayPrice) once").font(.subheadline)
                Text("One-time purchase, never renews").font(.caption)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .tint(prominent ? Color.accentColor : Color.secondary)
        .accessibilityLabel("\(product.displayName), \(product.displayPrice) once, one-time purchase, never renews")
    }
}

/// Settings → Plan for a subscriber (App Store or dabble.me): switch to PRO Lifetime. Shown once
/// Lifetime loads from the App Store (PlanView loads it); the subscription it replaces is
/// explained underneath.
struct LifetimeOffer: View {
    /// Where the current subscription is billed: "apple", or "stripe" for dabble.me's own (which
    /// the server ends after its paid period), or nil for anything else on the web.
    let billedBy: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.subscriptions
        Group {
            if let me = model.me, me.isPro, !me.isLifetime, me.sellsInApp, !store.belongsToOtherAccount,
               let lifetime = store.lifetimeProduct {
                Section {
                    VStack(spacing: 12) {
                        LifetimeButton(product: lifetime)
                        if let message = store.message {
                            Text(message)
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.secondary)
                        }
                        Text(LifetimeButton.terms + " " + afterwards)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 16) {
                            Link("Terms of Use", destination: AppConfig.webURL("terms"))
                            Link("Privacy Policy", destination: AppConfig.webURL("privacy"))
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 8)
                    // As in SubscribeOptions: each button and link takes only its own taps.
                    .buttonStyle(.borderless)
                    .disabled(store.isWorking)
                    .overlay {
                        if store.isWorking { ProgressView() }
                    }
                } header: {
                    Text("Switch to Lifetime")
                }
            }
        }
    }

    /// What happens to the subscription it replaces.
    private var afterwards: String {
        switch billedBy {
        case "apple":
            "Your App Store subscription keeps renewing until you cancel it: after buying, tap Cancel App Store Subscription here."
        case "stripe":
            "Your dabble.me subscription won't renew after its current paid period."
        default:
            "If you also pay for PRO somewhere else, cancel that subscription there."
        }
    }
}

/// What Dabble Me PRO includes, listed above the plans so the price comes with what it buys
/// (guideline 3.1.2(c)). Keep in step with the PRO checks in the app and on the server, and with
/// the Free/PRO line in ios/AppStore/metadata.md.
struct ProFeatureList: View {
    private struct Feature: Identifiable {
        let icon: String
        let text: String
        var id: String { text }
    }

    private var features: [Feature] {
        [
            Feature(icon: "magnifyingglass", text: "Search every entry you've written, and browse your #hashtags"),
            Feature(icon: "calendar.badge.clock", text: "On This Day: your entries from today's date in past years"),
            Feature(icon: "chart.bar", text: "Stats, and your year in review (Rewind)"),
            Feature(icon: "photo.on.rectangle", text: "Photos on your entries, up to \(AppModel.maxPhotos) each"),
            Feature(icon: "pencil", text: "Edit entries later, and add links"),
            Feature(icon: "envelope", text: "The \"How was your day?\" email on the days you choose"),
            Feature(icon: "link", text: "Connect AI assistants to your journal"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dabble Me PRO includes")
                .font(.headline)
            ForEach(features) { feature in
                Label {
                    Text(feature.text)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: feature.icon)
                        .foregroundStyle(.tint)
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Settings → Plan: what the account has and where it's managed, or the purchase.
struct PlanView: View {
    @Environment(AppModel.self) private var model
    @State private var managing = false
    /// When a plan bought on dabble.me renews (GET /api/v1/plan); nil until it's loaded.
    @State private var webSubscription: PlanDetails.WebSubscriptionInfo?

    var body: some View {
        List {
            if let me = model.me {
                if me.isLifetime {
                    Section {
                        LabeledContent("Plan", value: "PRO Lifetime")
                    } footer: {
                        Text("A one-time purchase: there's nothing to renew or cancel.")
                    }
                    if let other = me.appleSubscriptionToCancel {
                        Section {
                            Button("Cancel App Store Subscription") { managing = true }
                        } footer: {
                            Text(cancelText(other))
                        }
                    }
                } else if me.isProThroughApple {
                    Section {
                        LabeledContent("Plan", value: "PRO")
                        // In a grace period the paid-to date has passed: the footer says what to do.
                        if me.appleSubscription?.inGracePeriod != true,
                           let renewal = renewalText(me.appleSubscription?.expiresAt, willRenew: me.appleSubscription?.willRenew) {
                            LabeledContent(renewal.label, value: renewal.date)
                        }
                        Button("Manage Subscription") { managing = true }
                    } footer: {
                        Text(me.appleSubscription?.inGracePeriod == true
                             ? "The App Store couldn't renew your subscription. Update your payment details in Settings → your name → Subscriptions to keep PRO."
                             : "Billed by the App Store. Change or cancel it in Manage Subscription.")
                    }
                    LifetimeOffer(billedBy: "apple")
                } else if me.isPro {
                    Section {
                        LabeledContent("Plan", value: "PRO")
                        if let renewal = renewalText(webSubscription?.expiresAt, willRenew: webSubscription?.willRenew) {
                            LabeledContent(renewal.label, value: renewal.date)
                        }
                        // PRO on dabble.me and an App Store subscription too: that one can be cancelled here.
                        if me.appleSubscription != nil {
                            Button("Manage App Store Subscription") { managing = true }
                        }
                    } footer: {
                        Text(me.appleSubscription != nil
                             ? "Your PRO subscription is through dabble.me. This Apple Account is also paying for PRO: cancel it in Manage App Store Subscription."
                             : "Your PRO subscription is through dabble.me.")
                    }
                    .task { await loadWebSubscription() }
                    LifetimeOffer(billedBy: webSubscription?.provider == "Stripe" ? "stripe" : nil)
                } else if !me.sellsInApp {
                    Section {
                        LabeledContent("Plan", value: "Free")
                    } footer: {
                        Text("Dabble Me is closing, so PRO is no longer sold.")
                    }
                } else {
                    Section {
                        VStack(spacing: 16) {
                            SubscribeOptions()
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
        }
        .navigationTitle("Plan")
        // Lifetime's product, for LifetimeOffer (an empty view has no .task of its own to run).
        .task {
            guard model.me?.isPro == true, model.me?.isLifetime == false else { return }
            await model.subscriptions.loadProducts()
            await model.subscriptions.checkEntitlements()
        }
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: managing) { _, isShowing in
            // A change made in Apple's sheet reaches the server by notification; reload after.
            if !isShowing { Task { await model.refresh() } }
        }
    }

    private func loadWebSubscription() async {
        // An older server has no /plan: the page shows the plan without a date.
        let details: PlanDetails? = try? await model.api.get("api/v1/plan")
        webSubscription = details?.webSubscription
    }

    private func cancelText(_ other: Me.SubscriptionToCancel) -> String {
        let date = other.expiresAt.flatMap { ISO8601DateFormatter().date(from: $0) }
        let when = date.map { " on \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return "You have Lifetime, but your App Store subscription is still set to renew\(when). Cancel it so you aren't charged again."
    }

    private func renewalText(_ expiresAt: String?, willRenew: Bool?) -> (label: String, date: String)? {
        guard let raw = expiresAt, let date = ISO8601DateFormatter().date(from: raw) else { return nil }
        let formatted = date.formatted(date: .abbreviated, time: .omitted)
        return (willRenew == false ? "Ends" : "Renews", formatted)
    }
}

/// A Free account's line about a PRO feature ("… with Dabble Me PRO."), "Dabble Me PRO" in olive:
/// a tap opens Settings → Plan in a sheet, to upgrade. Plain words where the server can't take an
/// in-app purchase (Settings has no Plan page then either).
struct ProUpsellLine: View {
    /// The words before "Dabble Me PRO", and after it (usually a full stop).
    let before: String
    var after = "."
    @Environment(AppModel.self) private var model
    @State private var showingPlan = false

    private var opensPlan: Bool { model.me?.appleAccountToken != nil }

    private var text: Text {
        Text(before) + Text("Dabble Me PRO").foregroundStyle(opensPlan ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)) + Text(after)
    }

    var body: some View {
        if opensPlan {
            Button { showingPlan = true } label: {
                text.multilineTextAlignment(.leading).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens your plan, to upgrade.")
            .sheet(isPresented: $showingPlan) {
                NavigationStack {
                    PlanView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showingPlan = false }
                            }
                        }
                }
            }
        } else {
            text
        }
    }
}
