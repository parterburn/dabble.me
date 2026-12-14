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
