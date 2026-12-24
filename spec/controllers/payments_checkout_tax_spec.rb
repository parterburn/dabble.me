# frozen_string_literal: true

require "rails_helper"

# Web checkout turns on Stripe Tax (Colorado registration, tax-inclusive prices).
RSpec.describe PaymentsController, type: :controller do
  let(:user) { create(:user, plan: "Free") }

  before { sign_in user }

  it "asks Stripe to calculate tax and collect the address it needs" do
    expect(Stripe::Checkout::Session).to receive(:create)
      .with(hash_including(automatic_tax: { enabled: true }, billing_address_collection: "auto"))
      .and_return(double(url: "https://checkout.stripe.com/x"))
    get :checkout, params: { plan: "yearly" }
    expect(response).to redirect_to("https://checkout.stripe.com/x")
  end

  it "saves the collected address on an existing Stripe customer" do
    user.update!(stripe_id: "cus_123")
    allow(Stripe::Subscription).to receive(:list).and_return(double(data: []))
    expect(Stripe::Checkout::Session).to receive(:create)
      .with(hash_including(customer: "cus_123", customer_update: { address: "auto" }, automatic_tax: { enabled: true }))
      .and_return(double(url: "https://checkout.stripe.com/x"))
    get :checkout, params: { plan: "monthly" }
  end
end

RSpec.describe PaymentsController, type: :controller do
  let(:user) { create(:user, plan: "PRO Monthly PayHere").tap { |u| u.update!(stripe_id: "cus_123") } }
  let(:charge) { double(id: "ch_life", refunded: false, amount_refunded: 0, disputed: false) }

  before do
    sign_in user
    allow(Stripe::Price).to receive(:retrieve).with("price_life", api_key: anything).and_return(double(unit_amount: 9900))
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(double(latest_charge: charge))
  end

  around do |example|
    with_env("STRIPE_LIFETIME_PRICE" => "price_life") { example.run }
  end

  it "sells Lifetime as a one-time payment with Stripe Tax, even to a subscriber" do
    expect(Stripe::Checkout::Session).to receive(:create)
      .with(hash_including(mode: "payment", line_items: [{ price: "price_life", quantity: 1 }],
                           automatic_tax: { enabled: true }, billing_address_collection: "auto",
                           customer: "cus_123", customer_update: { address: "auto" },
                           metadata: { dabble_id: user.id, dabble_plan: "lifetime" }))
      .and_return(double(url: "https://checkout.stripe.com/life"))
    post :checkout, params: { plan: "lifetime" }
    expect(response).to redirect_to("https://checkout.stripe.com/life")
  end

  it "has a new Stripe customer made for an account without one" do
    user.update!(stripe_id: nil, plan: "Free")
    expect(Stripe::Checkout::Session).to receive(:create)
      .with(hash_including(customer_email: user.email, customer_creation: "always"))
      .and_return(double(url: "https://checkout.stripe.com/life"))
    post :checkout, params: { plan: "lifetime" }
  end

  it "sells nothing more to a Lifetime account" do
    user.update!(plan: "PRO Forever PayHere")
    expect(Stripe::Checkout::Session).not_to receive(:create)
    post :checkout, params: { plan: "lifetime" }
    expect(response).to redirect_to(settings_path)
    post :checkout, params: { plan: "yearly" }
    expect(response).to redirect_to(settings_path)
  end

  it "keeps Lifetime when an old subscription checkout's success page is visited" do
    user.update!(plan: "PRO Forever PayHere")
    session = OpenStruct.new(id: "cs_old", status: "complete", payment_status: "paid", client_reference_id: user.id.to_s,
                             customer: "cus_123", amount_total: 3600, subscription: "sub_old")
    allow(Stripe::Subscription).to receive(:retrieve).with("sub_old").and_return(double(status: "active"))
    allow(Stripe::Checkout::Session).to receive(:retrieve).with("cs_old").and_return(session)
    get :success, params: { session_id: "cs_old" }
    expect(user.reload.plan).to eq("PRO Forever PayHere")
  end

  it "tells a Gumroad subscriber to cancel Gumroad after buying Lifetime" do
    user.update!(plan: "PRO Yearly Gumroad", stripe_id: nil)
    allow(Stripe::Subscription).to receive(:list).and_return(double(data: []))
    session = Stripe::Checkout::Session.construct_from(
      id: "cs_life", mode: "payment", status: "complete", payment_status: "paid", client_reference_id: user.id.to_s,
      customer: "cus_life", invoice: "in_life", payment_intent: "pi_life", amount_total: 9900, metadata: { dabble_plan: "lifetime" }
    )
    allow(Stripe::Checkout::Session).to receive(:retrieve).with("cs_life").and_return(session)
    get :success, params: { session_id: "cs_life" }
    expect(user.reload.plan).to eq("PRO Forever PayHere")
    expect(flash[:notice]).to include("Gumroad subscription keeps renewing").and include("gumroad.com/login")
  end

  it "grants Lifetime on the success page and asks for an App Store subscription to be cancelled" do
    user.update!(plan: "Free", stripe_id: nil)
    AppleSubscription.create!(user: user, original_transaction_id: "9", environment: "Sandbox",
                              product_id: AppStore::MONTHLY_PRODUCT_ID, status: 1, expires_at: 10.days.from_now, auto_renew: true,
                              state_signed_at: Time.current)
    allow(Stripe::Subscription).to receive(:list).and_return(double(data: []))
    session = Stripe::Checkout::Session.construct_from(
      id: "cs_life", mode: "payment", status: "complete", payment_status: "paid", client_reference_id: user.id.to_s,
      customer: "cus_life", invoice: "in_life", payment_intent: "pi_life", amount_total: 9900, metadata: { dabble_plan: "lifetime" }
    )
    allow(Stripe::Checkout::Session).to receive(:retrieve).with("cs_life").and_return(session)

    get :success, params: { session_id: "cs_life" }
    expect(user.reload.plan).to eq("PRO Forever PayHere")
    expect(response).to redirect_to(settings_path)
    expect(flash[:notice]).to include("yours for life").and include("cancel it on your iPhone")
  end

  it "doesn't give a refunded Lifetime back when the success link is opened again" do
    user.update!(plan: "Free")
    allow(charge).to receive_messages(refunded: true, amount_refunded: 9900)
    session = Stripe::Checkout::Session.construct_from(
      id: "cs_life", mode: "payment", status: "complete", payment_status: "paid", client_reference_id: user.id.to_s,
      customer: "cus_life", invoice: "in_life", payment_intent: "pi_life", amount_total: 9900, metadata: { dabble_plan: "lifetime" }
    )
    allow(Stripe::Checkout::Session).to receive(:retrieve).with("cs_life").and_return(session)

    get :success, params: { session_id: "cs_life" }
    expect(user.reload.plan).to eq("Free")
    expect(response).to redirect_to(settings_path)
    expect(flash[:notice]).to include("refunded or disputed")
  end
end
