# frozen_string_literal: true

require "rails_helper"

# PRO Lifetime bought in the app: a non-consumable (me.dabble.ios.pro.lifetime).
RSpec.describe "Apple PRO Lifetime", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user) }
  let(:mobile_app) { MobileApp.ensure_application! }

  def auth(account)
    token = Doorkeeper::AccessToken.create!(application: mobile_app, resource_owner_id: account.id, scopes: MobileApp::SCOPE)
    { "Authorization" => "Bearer #{token.plaintext_token}" }
  end

  def json = JSON.parse(response.body)

  def post_transaction(transaction, as: user)
    post "/api/v1/apple_subscriptions", params: { signed_transaction: apple_pki.sign(transaction) }.to_json,
                                        headers: auth(as).merge("Content-Type" => "application/json")
  end

  def lifetime_transaction(**overrides)
    id = overrides.delete(:id) || "1000000077"
    apple_transaction(user: user, productId: AppStore::LIFETIME_PRODUCT_ID, type: "Non-Consumable",
                      transactionId: id, originalTransactionId: id, expiresDate: nil,
                      subscriptionGroupIdentifier: nil, webOrderLineItemId: nil, price: 99_000, **overrides)
  end

  def stub_apple_transaction(transaction)
    host = AppStore::ServerApi::HOSTS.fetch(transaction["environment"])
    stub_request(:get, "https://#{host}/inApps/v1/transactions/#{transaction['transactionId']}").to_return(
      status: 200, headers: { "Content-Type" => "application/json" },
      body: { signedTransactionInfo: apple_pki.sign(transaction) }.to_json
    )
  end

  it "makes a Free account PRO Lifetime, checked with Apple's transaction API" do
    transaction = lifetime_transaction
    stub = stub_apple_transaction(transaction)
    with_app_store_api do
      expect { post_transaction(transaction) }.to have_enqueued_mail(UserMailer, :thanks_for_paying)
    end

    expect(stub).to have_been_requested
    expect(response).to have_http_status(:ok)
    expect(json).to include("is_pro" => true, "lifetime" => true, "pro_source" => "apple", "apple_subscription_to_cancel" => nil)
    expect(json["apple_subscription"]).to include("product_id" => AppStore::LIFETIME_PRODUCT_ID, "expires_at" => nil, "will_renew" => false)
    expect(user.reload.plan).to eq("PRO Forever Apple")
    expect(user).to be_lifetime_pro
    expect(user.apple_subscriptions.sole).to be_entitles_pro
  end

  it "refuses a lifetime product that Apple doesn't call a non-consumable" do
    post_transaction(lifetime_transaction(type: "Auto-Renewable Subscription"))
    expect(response).to have_http_status(:unprocessable_content)
    expect(user.reload.plan).to eq("Free")
  end

  it "records the one-time payment as Lifetime" do
    allow(AppStore).to receive(:allowed_environments).and_return(%w[Production Sandbox])
    post_transaction(lifetime_transaction(environment: "Production"))
    expect(user.payments.sole).to have_attributes(amount: 99, comments: "Apple Lifetime")
  end

  it "goes back to Free when Apple refunds it" do
    post_transaction(lifetime_transaction)
    expect(user.reload.plan).to eq("PRO Forever Apple")

    post_transaction(lifetime_transaction(revocationDate: ms(Time.current), signedDate: ms(1.second.from_now)))
    expect(user.reload.plan).to eq("Free")
  end

  it "is never ended by the expiry checks" do
    post_transaction(lifetime_transaction)
    travel 3.years do
      UserDowngradeExpiredWorker.new.perform
      AppleSubscriptionRefreshWorker.new.perform
    end
    expect(user.reload.plan).to eq("PRO Forever Apple")
  end

  it "replaces an App Store subscription and asks for that subscription to be cancelled" do
    monthly = apple_transaction(user: user, originalTransactionId: "1000000005")
    post_transaction(monthly)
    expect(user.reload.plan).to eq("PRO Monthly Apple")

    post_transaction(lifetime_transaction)
    expect(user.reload.plan).to eq("PRO Forever Apple")
    expect(json["apple_subscription_to_cancel"]).to include("product_id" => AppStore::MONTHLY_PRODUCT_ID)
    expect(json["apple_subscription"]).to include("product_id" => AppStore::LIFETIME_PRODUCT_ID)

    get "/api/v1/me", headers: auth(user)
    expect(json).to include("lifetime" => true)
    expect(json["apple_subscription_to_cancel"]).to be_present
  end

  it "tells Paul when Apple renews a subscription on a Lifetime account" do
    allow(AppStore).to receive(:allowed_environments).and_return(%w[Production Sandbox])
    post_transaction(lifetime_transaction(environment: "Production"))
    expect do
      post_transaction(apple_transaction(user: user, environment: "Production", originalTransactionId: "1000000005"))
    end.to have_enqueued_mail(UserMailer, :apple_double_billing)
    expect(user.reload.plan).to eq("PRO Forever Apple")
  end

  it "takes over a Stripe subscription and sets it to end with its paid period" do
    user.update!(plan: "PRO Monthly PayHere", stripe_id: "cus_123")
    allow_any_instance_of(User).to receive(:has_active_stripe_subscription?).and_return(true)
    subscription = double(id: "sub_1", status: "active", cancel_at_period_end: false)
    allow(Stripe::Subscription).to receive(:list).with(customer: "cus_123", limit: 20).and_return(double(data: [subscription]))
    expect(Stripe::Subscription).to receive(:update).with("sub_1", cancel_at_period_end: true, metadata: { ended_for: "lifetime" })

    expect { post_transaction(lifetime_transaction) }.not_to have_enqueued_mail(UserMailer, :thanks_for_paying)
    expect(user.reload.plan).to eq("PRO Forever Apple")
    perform_enqueued_jobs(only: EndStripeSubscriptionsJob)
  end

  it "queues the Stripe cancellation again on later syncs, in case the first one was lost" do
    user.update!(plan: "PRO Monthly PayHere", stripe_id: "cus_123")
    allow_any_instance_of(User).to receive(:has_active_stripe_subscription?).and_return(true)
    post_transaction(lifetime_transaction)
    clear_enqueued_jobs

    AppStore::Entitlement.sync!(user.reload)
    expect(EndStripeSubscriptionsJob).to have_been_enqueued.with(user.id)
  end

  it "goes back to the Stripe plan, not Free, when Apple refunds Lifetime while that subscription is still paid" do
    user.update!(plan: "PRO Yearly PayHere", stripe_id: "cus_123")
    allow_any_instance_of(User).to receive(:has_active_stripe_subscription?).and_return(true)
    item = double(price: double(recurring: double(interval: "year")))
    subscription = double(id: "sub_1", status: "active", cancel_at_period_end: false, items: double(data: [item]))
    allow(Stripe::Subscription).to receive(:list).with(customer: "cus_123", limit: 20).and_return(double(data: [subscription]))
    allow(Stripe::Subscription).to receive(:update)

    post_transaction(lifetime_transaction)
    expect(user.reload.plan).to eq("PRO Forever Apple")

    post_transaction(lifetime_transaction(revocationDate: ms(Time.current), signedDate: ms(1.second.from_now)))
    expect(user.reload.plan).to eq("PRO Yearly PayHere")
  end

  it "goes back to an unexpired gifted year when Apple refunds Lifetime" do
    user.update!(plan: "PRO Gift")
    GiftRedemption.create!(user: user, code: "family2026", expires_at: 1.month.from_now)
    post_transaction(lifetime_transaction)
    expect(user.reload.plan).to eq("PRO Forever Apple")

    post_transaction(lifetime_transaction(revocationDate: ms(Time.current), signedDate: ms(1.second.from_now)))
    expect(user.reload.plan).to eq("PRO Gift")
  end

  it "keeps Apple Lifetime and asks to be retried when Stripe can't say what to fall back to" do
    user.update!(plan: "PRO Yearly PayHere", stripe_id: "cus_123")
    allow_any_instance_of(User).to receive(:has_active_stripe_subscription?).and_return(true)
    allow(Stripe::Subscription).to receive(:list).and_return(double(data: []))
    post_transaction(lifetime_transaction)
    expect(user.reload.plan).to eq("PRO Forever Apple")

    allow(AppStore::Entitlement).to receive(:active_subscription).and_return(nil) # refunded
    allow(Stripe::Subscription).to receive(:list).and_raise(Stripe::APIConnectionError, "down")
    expect { AppStore::Entitlement.sync!(user.reload) }.to raise_error(AppStore::TransientError)
    expect(user.reload.plan).to eq("PRO Forever Apple")
  end

  it "doesn't let one account's failed Stripe lookup stop the nightly check for the rest" do
    post_transaction(lifetime_transaction)
    allow(AppStore::Entitlement).to receive(:sync!).and_raise(AppStore::TransientError, "Stripe down")
    allow(Sentry).to receive(:capture_exception)
    expect { AppleSubscriptionRefreshWorker.new.perform }.not_to raise_error
    expect(Sentry).to have_received(:capture_exception).with(instance_of(AppStore::TransientError), anything)
  end

  it "leaves web Lifetime alone when the same person also buys it in the app" do
    user.update!(plan: "PRO Forever PayHere", stripe_id: "cus_123")
    post_transaction(lifetime_transaction)
    expect(user.reload.plan).to eq("PRO Forever PayHere")
  end

  it "doesn't list Lifetime as billing to cancel before deleting the account" do
    post_transaction(lifetime_transaction)
    expect(user.reload.separate_billing_to_cancel).to be_nil
  end
end
