# frozen_string_literal: true

require "rails_helper"

# Where the web offers PRO Lifetime: the pricing page and Settings, at the Stripe price.
RSpec.describe "PRO Lifetime on the web", type: :request do
  let(:user) { create(:user, plan: "Free") }

  around do |example|
    with_env("STRIPE_LIFETIME_PRICE" => "price_life") { example.run }
  end

  before do
    allow(Stripe::Price).to receive(:retrieve).and_return(double(unit_amount: 9900))
    sign_in user
  end

  it "shows Lifetime at the Stripe price on the pricing page" do
    get "/subscribe"
    expect(response.body).to include("Get Lifetime").and include("$99").and include("Never renews")
    expect(response.body).not_to include("PRO Lifetime")
  end

  it "doesn't push Lifetime on a subscriber in Settings, but links Cancel subscription" do
    user.update!(plan: "PRO Monthly PayHere", stripe_id: "cus_1")
    get edit_user_registration_path
    expect(response.body).not_to include("Get Lifetime")
    expect(response.body).to include("Cancel subscription")
  end

  describe "the cancel page" do
    let(:subscription) { double(id: "sub_1", status: "active", cancel_at_period_end: false, items: double(data: [])) }

    before do
      user.update!(plan: "PRO Monthly PayHere")
      user.update_column(:stripe_id, "cus_1")
      allow(subscription).to receive(:current_period_end).and_return(Time.zone.parse("2027-01-10").to_i)
      allow(Stripe::Subscription).to receive(:list).and_return(double(data: [subscription]))
    end

    it "offers Lifetime before Stripe's cancel page" do
      get cancel_subscription_path
      expect(response.body).to include("Get Lifetime").and include("$99").and include("Continue to cancel")
        .and include("January 10, 2027")
    end

    it "sends Continue to Stripe's cancel flow for that subscription" do
      allow(Stripe::BillingPortal::Session).to receive(:create).and_return(double(url: "https://billing.stripe.com/x"))
      post cancel_subscription_path
      expect(response).to redirect_to("https://billing.stripe.com/x")
      expect(Stripe::BillingPortal::Session).to have_received(:create)
        .with(hash_including(customer: "cus_1", flow_data: hash_including(type: "subscription_cancel",
                                                                           subscription_cancel: { subscription: "sub_1" })))
    end

    it "skips the offer and goes to billing when nothing is left to cancel" do
      allow(subscription).to receive(:cancel_at_period_end).and_return(true)
      get cancel_subscription_path
      expect(response).to redirect_to(billing_path)
    end

    it "makes no offer to a Lifetime account (existing PRO Forever plans too)" do
      user.update!(plan: "PRO Forever")
      get cancel_subscription_path
      expect(response).to redirect_to(billing_path)
      get edit_user_registration_path
      expect(response.body).not_to include("Cancel subscription")
    end
  end

  it "thanks a Lifetime account and offers nothing more" do
    user.update!(plan: "PRO Forever PayHere")
    get edit_user_registration_path
    expect(response.body).to include("A one-time purchase").and include("nothing to renew or cancel")
    expect(response.body).not_to include("PRO Lifetime")
    expect(response.body).not_to include("Get Lifetime")
  end

  describe "the homepage" do
    before { sign_out user }

    it "advertises Lifetime at the Stripe price in the pricing card and the FAQ" do
      get "/"
      expect(response.body).to include("once, no subscription").and include("$4/month, $40/year, or $99 once for life")
    end

    it "shows only the subscriptions when no price is set" do
      with_env("STRIPE_LIFETIME_PRICE" => nil) { get "/" }
      expect(response.body).to include("$4/month or $40/year")
      expect(response.body).not_to include("no subscription")
    end
  end

  %w[/support /journal-app /day-one-alternative /ohlife-alternative].each do |path|
    it "lists Lifetime with the other prices on #{path}, and leaves it out when no price is set" do
      sign_out user
      get path
      expect(response.body).to include("$4/month, $40/year, or $99 once for life")
      with_env("STRIPE_LIFETIME_PRICE" => nil) { get path }
      expect(response.body).to include("$4/month or $40/year")
      expect(response.body).not_to include("once for life")
    end
  end

  it "leaves Lifetime off the pages when no price is set" do
    with_env("STRIPE_LIFETIME_PRICE" => nil) do
      get "/subscribe"
      expect(response.body).not_to include("Get Lifetime")
    end
  end

  it "records a legacy PayHere renewal on a Lifetime account but keeps Lifetime" do
    user.update!(plan: "PRO Forever PayHere", payhere_id: "ph_1")
    expect do
      post "/payment_notify", params: { event: "payment.success",
                                        customer: { id: "ph_1", email: user.email },
                                        plan: { name: "Dabble Me PRO", price: 4, billing_interval: "month" } }
    end.to change { user.payments.count }.by(1)
    expect(user.reload.plan).to eq("PRO Forever PayHere")
  end
end
