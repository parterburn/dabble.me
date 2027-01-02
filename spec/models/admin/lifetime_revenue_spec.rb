# frozen_string_literal: true

require "rails_helper"

RSpec.describe Admin::LifetimeRevenue do
  subject(:revenue) { described_class.new }

  before { allow(Stripe::Subscription).to receive(:list).and_return(double(data: [])) }

  def stripe_session(user, cents: 9900)
    id = SecureRandom.hex(4)
    Stripe::Checkout::Session.construct_from(id: "cs_#{id}", invoice: "in_#{id}", payment_intent: "pi_#{id}",
                                             amount_total: cents, customer_details: { email: user.email })
  end

  def buy_on_web(cents: 9900)
    user = create(:user, plan: StripeLifetime::PLAN)
    session = stripe_session(user, cents: cents)
    StripeLifetime::Ledger.record(user, session)
    [user, session]
  end

  def record_apple(user, id, **overrides)
    transaction = apple_transaction(user: user, productId: AppStore::LIFETIME_PRODUCT_ID, type: "Non-Consumable",
                                    transactionId: id, originalTransactionId: id, expiresDate: nil,
                                    environment: "Production", price: 99_000, **overrides)
    snapshot = AppStore::Snapshot.new(transaction: transaction)
    AppStore::Subscriptions.record!(snapshot, payment_snapshots: [snapshot])
  end

  it "is zero before any sale" do
    expect(revenue).to have_attributes(total_cents: 0, count: 0, returned_count: 0, foreign_count: 0,
                                       foreign_totals: {}, unpriced_count: 0, unpaid_account_count: 0)
  end

  it "adds up Stripe and App Store purchases, including those of deleted accounts" do
    buy_on_web
    gone, = buy_on_web(cents: 14_950)
    gone.payments.update_all(user_id: nil)
    record_apple(create(:user, plan: "Free"), "a1")
    create(:payment, amount: 40, comments: "Stripe Yearly from lifetime@example.com")
    create(:payment, amount: 40, comments: "Apple Yearly", apple_transaction_id: "y1")

    expect(revenue).to have_attributes(total_cents: 34_750, count: 3)
    expect(revenue.providers).to eq([{ label: "Stripe", count: 2, cents: 24_850 }, { label: "App Store", count: 1, cents: 9_900 }])
  end

  it "leaves out refunded and disputed purchases" do
    user, session = buy_on_web
    StripeLifetime::Ledger.mark_returned(user, session)
    buyer = create(:user, plan: "Free")
    record_apple(buyer, "a1")
    record_apple(buyer, "a1", revocationDate: ms(Time.current), signedDate: ms(1.second.from_now))

    expect(revenue).to have_attributes(total_cents: 0, count: 0, returned_count: 2)
  end

  it "keeps other currencies apart, in their own currency" do
    record_apple(create(:user, plan: "Free"), "a1", currency: "EUR")
    record_apple(create(:user, plan: "Free"), "a2", currency: "EUR", price: 49_500)
    record_apple(create(:user, plan: "Free"), "a3", currency: "JPY", price: 15_000_000)

    expect(revenue).to have_attributes(total_cents: 0, count: 0, foreign_count: 3, unpaid_account_count: 0)
    expect(revenue.foreign_totals).to eq("EUR" => 148.5, "JPY" => 15_000)
  end

  it "leaves out comps and counts the accounts that have no purchase" do
    buy_on_web(cents: 0)
    create(:user, plan: Gift::LIFETIME_PLAN)
    create(:payment, user: create(:user, plan: "PRO Forever"), amount: 100, comments: "Stripe Lifetime from cash")
    record_apple(create(:user, plan: "Free"), "sandbox", environment: "Sandbox")
    record_apple(create(:user, plan: "Free"), "free", price: 0)
    buy_on_web

    expect(revenue).to have_attributes(total_cents: 9_900, count: 1, returned_count: 0,
                                       unpriced_count: 1, unpaid_account_count: 3)
  end
end
