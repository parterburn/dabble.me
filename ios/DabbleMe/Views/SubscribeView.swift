import StoreKit
import SwiftUI

/// The in-app purchase of Dabble Me PRO: what PRO includes, a plan picker (Yearly, Monthly,
/// Lifetime) with one Buy button, and the terms Apple asks for (guideline 3.1.2: each plan's
/// title, length and price, that subscriptions renew, that Lifetime is paid once, Restore
/// Purchases, and links to the Terms of Use and Privacy Policy). Shown only to a Free account the
/// server can sell to; an account that's PRO already, or whose Apple Account pays for another
/// Dabble Me account, gets no purchase buttons.
struct SubscribeOptions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.purchase) private var purchase
    /// The plan the Buy button buys. Yearly until another is picked.
    @State private var selectedID: Product.ID = SubscriptionStore.yearlyID

    var body: some View {
        let store = model.subscriptions
        if let me = model.me, !me.isPro, me.sellsInApp {
            VStack(spacing: 16) {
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
                    VStack(spacing: 8) {
                        ForEach(store.products, id: \.id) { product in
                            planRow(product, store: store)
                        }
                    }
                    if let product = selected(in: store) {
                        Button {
                            Task { await store.buy(product, with: purchase) }
                        } label: {
                            Text(buyTitle(product, store: store))
                                .font(.headline)
                                // The accent is a light sage in dark mode: white on it is ~2:1.
                                // The page's own background color reads on it in both modes.
                                .foregroundStyle(Color(.systemBackground))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                if let message = store.message {
                    Text(message)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                // App Review read this cut off in a List row ("until you canc…", 1.2 (159)): it
                // must always show in full, so it takes the height it needs.
                Text(Self.renewalTerms(hasFreeTrial: !store.freeTrials.isEmpty, hasLifetime: store.lifetimeProduct != nil))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    // Apple's own sign-in prompt may follow (AppStore.sync): that's Apple's to explain.
                    Button("Restore Purchases") {
                        Task { await store.restore() }
                    }
                    Text("·").foregroundStyle(.secondary)
                    Link("Terms", destination: AppConfig.webURL("terms"))
                    Text("·").foregroundStyle(.secondary)
                    Link("Privacy", destination: AppConfig.webURL("privacy"))
                }
                .font(.caption)
            }
            // Inside a List row (Settings → Plan) every default-style button and link in the row
            // would answer a tap anywhere in it, so a tap on Restore Purchases opened the Privacy
            // Policy. Borderless buttons take only their own taps; the others set their own style.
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
    /// renews, and how to cancel. With Lifetime on offer, says too that it's paid once.
    static func renewalTerms(hasFreeTrial: Bool, hasLifetime: Bool = false) -> String {
        let charge = hasFreeTrial
            ? "Payment is charged to your Apple Account when a free trial ends, or at purchase if you're not eligible for one."
            : "Payment is charged to your Apple Account at purchase."
        let renewal = charge + " Subscriptions renew automatically at the same price and length unless cancelled at least 24 hours before the period ends. Manage or cancel in Settings → your name → Subscriptions."
        return hasLifetime ? renewal + " " + lifetimeTerms : renewal
    }

    /// Lifetime's line in the terms.
    static let lifetimeTerms = "PRO Lifetime is a one-time purchase that never renews."

    private func selected(in store: SubscriptionStore) -> Product? {
        store.products.first { $0.id == selectedID } ?? store.products.first
    }

    private func buyTitle(_ product: Product, store: SubscriptionStore) -> String {
        if product.subscription == nil { return "Buy Lifetime for \(product.displayPrice)" }
        if store.freeTrials[product.id] != nil { return "Start Free Trial" }
        return "Subscribe for \(product.pricePerPeriod)"
    }

    /// One plan in the picker: name, what kind of purchase it is, and its price (guideline
    /// 3.1.2(c): the price billed is the most prominent; a trial is the smaller line under it).
    private func planRow(_ product: Product, store: SubscriptionStore) -> some View {
        let isSelected = product.id == selected(in: store)?.id
        let trial = store.freeTrials[product.id]
        // The name and price already say how long ("PRO Yearly", "$39.99 a year"): this line
        // only says whether it renews.
        let kind = product.subscription == nil ? "Never renews" : "Auto-renews"
        let price = product.subscription == nil ? "\(product.displayPrice) once" : product.pricePerPeriod
        return Button {
            selectedID = product.id
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.5), lineWidth: isSelected ? 6 : 1.5)
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.displayName).font(.subheadline.weight(.semibold))
                    Text(kind)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(price).font(.subheadline.weight(.semibold))
                    if let trial {
                        Text(trial)
                            .font(.caption)
                            .foregroundStyle(.tint)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([product.displayName, price, trial, kind].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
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
            Feature(icon: "slab-search", text: "Search all your entries and #hashtags"),
            Feature(icon: "slab-calendar", text: "On This Day memories from past years"),
            Feature(icon: "slab-chart-bar", text: "Stats and your yearly Rewind"),
            Feature(icon: "slab-image", text: "Up to \(AppModel.maxPhotos) photos on each entry"),
            Feature(icon: "slab-clipboard", text: "Entry templates, from the library or your own"),
            Feature(icon: "slab-edit", text: "Edit past entries and add links"),
            Feature(icon: "slab-envelope", text: "\"How was your day?\" emails on your days"),
            Feature(icon: "slab-link", text: "Connect AI assistants to your journal"),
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
                    appIcon(feature.icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 15, height: 15)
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
    /// Before Apple's Manage Subscription sheet (where an App Store subscription is cancelled):
    /// PRO Lifetime offered once more.
    @State private var offeringLifetime = false
    @Environment(\.purchase) private var purchase
    /// When a plan bought on dabble.me renews (GET /api/v1/plan); nil until it's loaded.
    @State private var webSubscription: PlanDetails.WebSubscriptionInfo?

    var body: some View {
        List {
            if let me = model.me {
                if me.isLifetime {
                    Section {
                        LabeledContent("Plan", value: "PRO Lifetime")
                    } footer: {
                        Text("A one-time purchase: there's nothing to renew or cancel.").listNote()
                    }
                    if let other = me.appleSubscriptionToCancel {
                        Section {
                            Button("Cancel App Store Subscription") { managing = true }
                        } footer: {
                            Text(cancelText(other)).listNote()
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
                        Button("Manage Subscription") {
                            if lifetimeOnOffer != nil { offeringLifetime = true } else { managing = true }
                        }
                    } footer: {
                        Text(me.appleSubscription?.inGracePeriod == true
                             ? "The App Store couldn't renew your subscription. Update your payment details in Settings → your name → Subscriptions to keep PRO."
                             : "Billed by the App Store. Change or cancel it in Manage Subscription.")
                            .listNote()
                    }
                    // A Lifetime purchase from "Thinking of cancelling?": what happened to it
                    // (failed, waiting for approval, or paid but not yet recorded).
                    if let message = model.subscriptions.message {
                        Section {
                            Text(message)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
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
                            .listNote()
                    }
                    .task { await loadWebSubscription() }
                } else if !me.sellsInApp {
                    Section {
                        LabeledContent("Plan", value: "Free")
                    } footer: {
                        Text("Dabble Me is closing, so PRO is no longer sold.").listNote()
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
        .paperList()
        .navigationTitle("Plan")
        // Lifetime's product, offered before an App Store subscriber manages (or cancels) theirs.
        .task {
            guard model.me?.isProThroughApple == true, model.me?.isLifetime == false else { return }
            await model.subscriptions.loadProducts()
            await model.subscriptions.checkEntitlements()
        }
        .confirmationDialog("Thinking of cancelling?", isPresented: $offeringLifetime, titleVisibility: .visible,
                            presenting: lifetimeOnOffer) { lifetime in
            Button("Get PRO Lifetime for \(lifetime.displayPrice)") {
                Task { await buyLifetimeThenCancel(lifetime) }
            }
            Button("Manage Subscription") { managing = true }
            Button("Not Now", role: .cancel) {}
        } message: { lifetime in
            Text("Pay \(lifetime.displayPrice) once and keep PRO for good. Apple doesn't let us cancel your subscription for you, so we'll open it right after you buy.")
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

    /// Lifetime bought from "Thinking of cancelling?": the App Store subscription it replaces
    /// can only be cancelled by the subscriber (Apple has no way for an app or server to do it),
    /// so Apple's Manage Subscriptions sheet opens as soon as the server has the purchase.
    private func buyLifetimeThenCancel(_ lifetime: Product) async {
        await model.subscriptions.buy(lifetime, with: purchase)
        guard model.me?.isLifetime == true, model.me?.appleSubscriptionToCancel != nil else { return }
        // Let the App Store's purchase sheet finish closing first, or the next sheet won't show.
        try? await Task.sleep(for: .milliseconds(600))
        managing = true
    }

    /// Lifetime, when it can be offered to this App Store subscriber.
    private var lifetimeOnOffer: Product? {
        guard let me = model.me, me.isProThroughApple, !me.isLifetime, me.sellsInApp,
              !model.subscriptions.belongsToOtherAccount else { return nil }
        return model.subscriptions.lifetimeProduct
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
