# frozen_string_literal: true

require "rails_helper"

RSpec.describe StripeLifetime do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { create(:user, plan: "Free") }

  def session(**overrides)
    Stripe::Checkout::Session.construct_from({
      id: "cs_life", object: "checkout.session", mode: "payment", status: "complete", payment_status: "paid",
      client_reference_id: user.id.to_s, customer: "cus_life", invoice: "in_life", payment_intent: "pi_life",
      amount_total: 9900, metadata: { dabble_id: user.id.to_s, dabble_plan: "lifetime" },
      customer_details: { email: user.email }
    }.merge(overrides))
  end

  before do
    allow(Stripe::Subscription).to receive(:list).and_return(double(data: []))
  end

  describe ".fulfill!" do
    it "makes the account PRO Lifetime and records the payment once" do
      expect { described_class.fulfill!(session) }.to have_enqueued_mail(UserMailer, :thanks_for_paying)
      described_class.fulfill!(session) # the webhook after the success page

      user.reload
      expect(user.plan).to eq("PRO Forever PayHere")
      expect(user.stripe_id).to eq("cus_life")
      expect(user).to be_lifetime_pro
      expect(user.payments.sole).to have_attributes(amount: 99, stripe_invoice_id: "in_life")
    end

    it "takes over from Apple Lifetime bought meanwhile, so an Apple refund can't end it, and flags the double purchase" do
      user.update!(plan: "PRO Forever Apple")
      expect { described_class.fulfill!(session) }.to have_enqueued_mail(UserMailer, :lifetime_bought_twice)
      expect(user.reload.plan).to eq("PRO Forever PayHere")

      expect { described_class.fulfill!(session) }.not_to have_enqueued_mail(UserMailer, :lifetime_bought_twice)
    end

    it "keeps the account's existing Stripe customer, so that customer's subscriptions are ended" do
      user.update_column(:stripe_id, "cus_sub")
      described_class.fulfill!(session(customer: "cus_other"))
      expect(user.reload.stripe_id).to eq("cus_sub")
    end

    it "does nothing for an unpaid session, a subscription session or another account" do
      described_class.fulfill!(session(payment_status: "unpaid"))
      described_class.fulfill!(session(mode: "subscription"))
      described_class.fulfill!(session(metadata: {}))
      described_class.fulfill!(session(client_reference_id: "0"))
      expect(user.reload.plan).to eq("Free")
      expect(Payment.count).to eq(0)
    end

    it "ends a subscriber's Stripe subscription with its paid period, and cancels one behind on payment" do
      user.update!(plan: "PRO Yearly PayHere", stripe_id: "cus_life")
      active = double(id: "sub_a", status: "active", cancel_at_period_end: false)
      past_due = double(id: "sub_b", status: "past_due", cancel_at_period_end: false)
      ending = double(id: "sub_c", status: "active", cancel_at_period_end: true)
      allow(Stripe::Subscription).to receive(:list).with(customer: "cus_life", limit: 20)
                                                   .and_return(double(data: [active, past_due, ending]))
      expect(Stripe::Subscription).to receive(:update).with("sub_a", cancel_at_period_end: true, metadata: { ended_for: "lifetime" })
      expect(Stripe::Subscription).to receive(:cancel).with("sub_b")

      perform_enqueued_jobs(only: EndStripeSubscriptionsJob) { described_class.fulfill!(session) }
      expect(user.reload.plan).to eq("PRO Forever PayHere")
    end

    it "ends the old subscription in a job that Stripe failures retry, queued again on every delivery" do
      user.update!(plan: "PRO Monthly PayHere", stripe_id: "cus_life")
      allow(UserMailer).to receive(:thanks_for_paying).and_raise(StandardError, "mail down")
      expect { described_class.fulfill!(session) }.to raise_error(StandardError, "mail down")
      expect(EndStripeSubscriptionsJob).to have_been_enqueued.with(user.id)
      expect(user.reload.plan).to eq("PRO Forever PayHere")

      described_class.fulfill!(session) # the webhook's redelivery, Lifetime already granted
      expect(EndStripeSubscriptionsJob).to have_been_enqueued.with(user.id).twice

      allow(Stripe::Subscription).to receive(:list).and_raise(Stripe::APIConnectionError.new("down"))
      expect { EndStripeSubscriptionsJob.perform_now(user.id) }.to raise_error(Stripe::APIConnectionError)
    end
  end

  describe "the account afterwards" do
    before { described_class.fulfill!(session) }

    it "is never downgraded by the expiry check" do
      travel 3.years do
        UserDowngradeExpiredWorker.new.perform
      end
      expect(user.reload.plan).to eq("PRO Forever PayHere")
    end

    it "shows no renewal date in the app" do
      expect(WebSubscription.for(user.reload)).to be_nil
    end

    it "is counted as lifetime in the revenue numbers, not MRR" do
      revenue = RevenueMetrics.current
      expect(revenue.lifetime_subscriber_count).to eq(1)
      expect(revenue.recurring_subscriber_count).to eq(0)
    end

    it "keeps its plan when an App Store subscription comes and goes" do
      AppleSubscription.create!(user: user, original_transaction_id: "9", environment: "Sandbox",
                                product_id: AppStore::MONTHLY_PRODUCT_ID, status: 1, expires_at: 1.day.from_now, auto_renew: true,
                                state_signed_at: Time.current)
      AppStore::Entitlement.sync!(user.reload)
      expect(user.reload.plan).to eq("PRO Forever PayHere")
      expect(AppStore::Entitlement.subscription_to_cancel(user)).to be_present
    end
  end

  describe ".display_price" do
    it "shows the Stripe price's amount, and nothing when it's unset or Stripe can't say" do
      expect(described_class.display_price).to be_nil
      with_env("STRIPE_LIFETIME_PRICE" => "price_life") do
        allow(Stripe::Price).to receive(:retrieve).and_return(double(unit_amount: 14_950))
        expect(described_class.display_price).to eq("$149.50")
        allow(Stripe::Price).to receive(:retrieve).and_return(double(unit_amount: 9900))
        expect(described_class.display_price).to eq("$99")
        allow(Stripe::Price).to receive(:retrieve).and_raise(Stripe::APIConnectionError.new("down"))
        expect(described_class.display_price).to be_nil
        expect(described_class).not_to be_available
      end
    end
  end

  describe "Stripe webhooks" do
    def deliver(type, object)
      StripeEvent.instrument(Stripe::Event.construct_from({ id: "evt_#{SecureRandom.hex(4)}", type: type, data: { object: object } }))
    end

    it "grants Lifetime from checkout.session.completed" do
      deliver("checkout.session.completed", session.to_hash)
      expect(user.reload.plan).to eq("PRO Forever PayHere")
    end

    context "on a Lifetime account" do
      before do
        described_class.fulfill!(session)
        user.reload
      end

      it "ends a subscription checkout finished after Lifetime was bought" do
        clear_enqueued_jobs
        deliver("checkout.session.completed", session(id: "cs_sub", mode: "subscription", metadata: {}).to_hash)
        expect(EndStripeSubscriptionsJob).to have_been_enqueued.with(user.id)
        expect(user.reload.plan).to eq("PRO Forever PayHere")
      end

      it "skips Lifetime's own one-time invoice" do
        invoice = { id: "in_life", customer: "cus_life", amount_paid: 9900, customer_email: user.email,
                    lines: { data: [{ plan: nil, metadata: {} }] } }
        expect { deliver("invoice.payment_succeeded", invoice) }.not_to raise_error
        expect(user.payments.count).to eq(1)
      end

      it "records a straggling subscription invoice but keeps Lifetime" do
        invoice = { id: "in_sub", customer: "cus_life", amount_paid: 400, customer_email: user.email,
                    lines: { data: [{ plan: { interval: "month" }, metadata: {} }] } }
        deliver("invoice.payment_succeeded", invoice)
        expect(user.reload.plan).to eq("PRO Forever PayHere")
        expect(user.payments.count).to eq(2)
      end

      it "ignores subscription updates and failed-payment cancellations" do
        deliver("customer.subscription.updated", { id: "sub_a", customer: "cus_life", cancel_at_period_end: false,
                                                   items: { data: [{ price: { recurring: { interval: "month" } } }] } })
        allow_any_instance_of(User).to receive(:has_active_stripe_subscription?).and_return(false)
        deliver("customer.subscription.deleted", { id: "sub_a", customer: "cus_life",
                                                   cancellation_details: { reason: "payment_failed" } })
        expect(user.reload.plan).to eq("PRO Forever PayHere")
      end
    end
  end
end
