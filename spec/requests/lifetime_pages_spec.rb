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
    expect(response.body).to include("Get Lifetime").and include("$99")
  end

  it "offers a subscriber the switch in Settings" do
    user.update!(plan: "PRO Monthly PayHere")
    get edit_user_registration_path
    expect(response.body).to include("Switch to PRO Lifetime: $99 once")
  end

  it "thanks a Lifetime account and offers nothing more" do
    user.update!(plan: "PRO Forever PayHere")
    get edit_user_registration_path
    expect(response.body).to include("PRO Lifetime").and include("nothing to renew or cancel")
    expect(response.body).not_to include("Get Lifetime")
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
