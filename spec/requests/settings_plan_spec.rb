# frozen_string_literal: true

require "rails_helper"

# Settings' Plan card, for someone who pays: which plan, when it renews, and where to change it.
RSpec.describe "The Plan card in Settings", type: :request do
  let(:user) { create(:user, plan: "PRO Yearly PayHere", stripe_id: "cus_123", send_timezone: "Mountain Time (US & Canada)") }
  let(:renews) { 5.months.from_now.change(hour: 18) }
  let(:renews_on) { renews.in_time_zone(user.send_timezone).strftime("%B %-d, %Y") }
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }

  before do
    allow(Stripe::Customer).to receive(:update)
    Rack::Attack.cache # keeps the first Rails.cache it sees, so it mustn't be this one
    allow(Rails).to receive(:cache).and_return(cache)
    sign_in user
  end

  def plan
    get edit_user_registration_path
    Capybara.string(response.body).find("#plan")
  end

  def stripe_says(cancelled: false)
    item = { object: "subscription_item", current_period_end: renews.to_i }
    subscription = { object: "subscription", id: "sub_1", status: "active", cancel_at_period_end: cancelled, cancel_at: nil,
                     items: { object: "list", data: [item] } }
    allow(Stripe::Subscription).to receive(:list)
      .and_return(Stripe::ListObject.construct_from(object: "list", data: [subscription]))
  end

  it "names the plan and doesn't wait for Stripe to show the page" do
    allow(Stripe::Subscription).to receive(:list)
    expect(plan).to have_link("PRO Yearly").and have_css("[data-plan-path='#{plan_renewal_path}']").and have_no_text("Renews")
    expect(Stripe::Subscription).not_to have_received(:list)
  end

  it "says when it renews once Stripe has, with Manage before Cancel" do
    stripe_says
    get plan_renewal_path
    expect(response.body).to include("Renews on #{renews_on}.")

    card = plan
    expect(card).to have_text("Renews on #{renews_on}.").and have_no_css("[data-plan-path]")
    expect(card.all("a").map { |link| link.text.squish }).to eq ["PRO Yearly", "Manage your subscription at Stripe", "Cancel subscription"]
    expect(Stripe::Subscription).to have_received(:list).once
  end

  it "says when a cancelled one ends, with nothing left to cancel" do
    stripe_says(cancelled: true)
    get plan_renewal_path
    expect(plan).to have_text("Ends on #{renews_on}. It won't renew.").and have_no_link("Cancel subscription")
  end

  it "asks Stripe again after a visit to its billing pages" do
    stripe_says
    get plan_renewal_path
    allow(Stripe::BillingPortal::Session).to receive(:create).and_return(double(url: "https://billing.stripe.com/x", present?: true))
    get billing_path
    expect(plan).to have_css("[data-plan-path]")
  end

  it "gives no date after a failed payment" do
    stripe_says
    get plan_renewal_path
    user.update_columns(payment_failed_at: Time.current)
    expect(plan).to have_no_text("Renews")
  end

  it "gives Apple's date only when Apple has said whether it renews" do
    user.update_columns(plan: "PRO Monthly Apple", stripe_id: nil)
    subscription = AppleSubscription.create!(user: user, original_transaction_id: "1", environment: AppStore::PRODUCTION, status: 1,
                                             product_id: AppStore::MONTHLY_PRODUCT_ID, expires_at: renews, state_signed_at: Time.current)
    expect(plan).to have_link("PRO Monthly").and have_link("Manage your subscription in the App Store")
      .and have_no_text("Renews").and have_no_link("Cancel subscription")

    subscription.update!(auto_renew: true)
    expect(plan).to have_text("Renews on #{renews_on}.")
  end

  it "gives the date of the App Store plan it names, when an older one is still running out" do
    { "1" => [:MONTHLY, 1.week.from_now, false], "2" => [:YEARLY, renews, true] }.each do |id, (period, ends, renewing)|
      AppleSubscription.create!(user: user, original_transaction_id: id, environment: AppStore::PRODUCTION, status: 1, auto_renew: renewing,
                                product_id: AppStore.const_get("#{period}_PRODUCT_ID"), expires_at: ends, state_signed_at: Time.current)
    end
    user.update_columns(plan: "PRO Yearly Apple", stripe_id: nil)
    expect(plan).to have_link("PRO Yearly").and have_text("Renews on #{renews_on}.")
  end

  it "has no date for PayPal, which doesn't say" do
    user.update_columns(plan: "PRO Monthly PayPal", stripe_id: nil)
    expect(plan).to have_link("Manage your subscription at PayPal").and have_no_text("Renews").and have_no_css("[data-plan-path]")
  end

  it "needs someone signed in to ask" do
    sign_out user
    get plan_renewal_path
    expect(response).to redirect_to(new_user_session_path)
  end
end
