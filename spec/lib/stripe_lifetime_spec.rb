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

  let(:charge) { double(id: "ch_life", refunded: false, amount_refunded: 0, disputed: false) }

  before do
    allow(Stripe::Subscription).to receive(:list).and_return(double(data: []))
    allow(Stripe::PaymentIntent).to receive(:retrieve).with({ id: "pi_life", expand: ["latest_charge"] })
                                                      .and_return(double(latest_charge: charge))
  end

  def refund!(cents = 9900)
    allow(charge).to receive_messages(refunded: cents == 9900, amount_refunded: cents)
  end

  def dispute!(status)
    allow(charge).to receive(:disputed).and_return(true)
    allow(Stripe::Dispute).to receive(:list).with(charge: "ch_life").and_return(double(data: [double(status: status)]))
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

    it "asks Stripe once a minute, not on every page, while Stripe is down" do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      allow(Stripe::Price).to receive(:retrieve).and_raise(Stripe::APIConnectionError.new("down"))
      with_env("STRIPE_LIFETIME_PRICE" => "price_life") do
        2.times { expect(described_class.display_price).to be_nil }
        expect(Stripe::Price).to have_received(:retrieve).once

        allow(Stripe::Price).to receive(:retrieve).and_return(double(unit_amount: 9900))
        travel(61.seconds) { expect(described_class.display_price).to eq("$99") }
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

    it "grants Lifetime when a partial refund lands before the checkout is fulfilled" do
      allow(Stripe::Checkout::Session).to receive(:list).with(payment_intent: "pi_life", limit: 1)
                                                        .and_return(double(data: [session]))
      refund!(2000)
      deliver("charge.refunded", { id: "ch_life", object: "charge", payment_intent: "pi_life" })
      expect(user.reload.plan).to eq("PRO Forever PayHere")
      expect(user.payments.sole).to have_attributes(amount: 99, stripe_invoice_id: "in_life")

      user.payments.destroy_all
      user.update!(plan: "Free")
      described_class.fulfill!(session)
      expect(user.reload.plan).to eq("PRO Forever PayHere")
    end

    context "when a Lifetime payment is refunded or disputed" do
      before do
        described_class.fulfill!(session)
        allow(Stripe::Checkout::Session).to receive(:list).with(payment_intent: "pi_life", limit: 1)
                                                          .and_return(double(data: [session]))
      end

      let(:refunded_charge) { { id: "ch_life", object: "charge", payment_intent: "pi_life" } }
      let(:dispute) { { id: "du_life", object: "dispute", charge: "ch_life", payment_intent: "pi_life" } }

      it "ends Lifetime on a full refund, and the old session never brings it back" do
        refund!
        expect { deliver("charge.refunded", refunded_charge) }
          .to have_enqueued_mail(UserMailer, :downgraded).with(user, lifetime: true)
        expect(user.reload.plan).to eq("Free")
        expect(user.payments.sole).to have_attributes(amount: 0, comments: end_with("(refunded or disputed)"))

        described_class.fulfill!(session)
        deliver("checkout.session.completed", session.to_hash)
        expect(user.reload.plan).to eq("Free")

        expect { deliver("charge.refunded", refunded_charge) }.not_to have_enqueued_mail(UserMailer, :downgraded)
      end

      it "keeps Lifetime on a partial refund, but doesn't grant it again after a downgrade by hand" do
        refund!(2000)
        deliver("charge.refunded", refunded_charge)
        expect(user.reload.plan).to eq("PRO Forever PayHere")

        user.update!(plan: "Free")
        described_class.fulfill!(session)
        expect(user.reload.plan).to eq("Free")
      end

      it "ends Lifetime on a chargeback and gives it back when the dispute is won" do
        dispute!("needs_response")
        deliver("charge.dispute.created", dispute)
        expect(user.reload.plan).to eq("Free")

        dispute!("won")
        deliver("charge.dispute.closed", dispute)
        expect(user.reload.plan).to eq("PRO Forever PayHere")
        expect(user.payments.sole).to have_attributes(amount: 99, comments: "Stripe Lifetime from #{user.email}")
      end

      it "gives Lifetime back after a won dispute on a payment that was partly refunded before" do
        refund!(2000)
        dispute!("needs_response")
        deliver("charge.dispute.created", dispute)
        expect(user.reload.plan).to eq("Free")

        dispute!("won")
        deliver("charge.dispute.closed", dispute)
        expect(user.reload.plan).to eq("PRO Forever PayHere")
        expect(user.payments.sole.amount).to eq(99)
      end

      it "grants Lifetime after a won dispute that opened before the checkout was fulfilled" do
        user.payments.destroy_all
        user.update!(plan: "Free")
        dispute!("needs_response")
        deliver("charge.dispute.created", dispute)
        described_class.fulfill!(session)
        expect(user.reload.plan).to eq("Free")
        expect(user.payments.sole.amount).to eq(0)

        dispute!("won")
        deliver("charge.dispute.closed", dispute)
        expect(user.reload.plan).to eq("PRO Forever PayHere")
        expect(user.payments.sole.amount).to eq(99)
      end

      it "corrects the payment of a deleted account" do
        user.payments.update_all(user_id: nil)
        User.where(id: user.id).delete_all
        refund!
        deliver("charge.refunded", refunded_charge)
        expect(Payment.sole).to have_attributes(user_id: nil, amount: 0)
      end

      it "asks Stripe under the account's lock, so a refund handled meanwhile isn't overwritten" do
        # The refund webhook finishes just before this fulfillment gets the lock.
        allow(User).to receive(:find_by).and_wrap_original do |find, *args|
          find.call(*args).tap do |found|
            allow(User).to receive(:find_by).and_call_original
            refund!
            deliver("charge.refunded", refunded_charge)
            expect(found.class.find(found.id).plan).to eq("Free")
          end
        end
        described_class.fulfill!(session)
        expect(user.reload.plan).to eq("Free")
        expect(user.payments.sole.amount).to eq(0)
      end

      it "leaves Lifetime off when the dispute is lost" do
        dispute!("lost")
        deliver("charge.dispute.closed", dispute)
        expect(user.reload.plan).to eq("Free")
      end

      it "keeps Lifetime through an inquiry, until it becomes a chargeback" do
        dispute!("warning_needs_response")
        deliver("charge.dispute.created", dispute)
        expect(user.reload.plan).to eq("PRO Forever PayHere")

        dispute!("needs_response")
        deliver("charge.dispute.funds_withdrawn", dispute)
        expect(user.reload.plan).to eq("Free")
      end

      it "goes back to a subscription that's still paid for, or to Apple Lifetime" do
        yearly = Stripe::Subscription.construct_from(id: "sub_a", status: "active", items: { data: [{ price: { recurring: { interval: "year" } } }] })
        allow(Stripe::Subscription).to receive(:list).and_return(double(data: [yearly]))
        refund!
        expect { deliver("charge.refunded", refunded_charge) }.not_to have_enqueued_mail(UserMailer, :downgraded)
        expect(user.reload.plan).to eq("PRO Yearly PayHere")

        user.update!(plan: described_class::PLAN)
        AppleSubscription.create!(user: user, original_transaction_id: "9", environment: "Sandbox", status: 1, auto_renew: false,
                                  product_id: AppStore::LIFETIME_PRODUCT_ID, state_signed_at: Time.current)
        deliver("charge.refunded", refunded_charge)
        expect(user.reload.plan).to eq("PRO Forever Apple")
      end

      it "keeps Lifetime when it was paid for twice and one payment is refunded" do
        Payment.create!(user: user, amount: 99, date: Time.current, stripe_invoice_id: "in_second", comments: "Stripe Lifetime from #{user.email}")
        refund!
        deliver("charge.refunded", refunded_charge)
        expect(user.reload.plan).to eq("PRO Forever PayHere")
      end

      it "leaves a plan set by hand, and changes nothing when Stripe can't be asked" do
        refund!
        allow(Stripe::Subscription).to receive(:list).and_raise(Stripe::APIConnectionError.new("down"))
        user.update_column(:stripe_id, "cus_life")
        expect { deliver("charge.refunded", refunded_charge) }.to raise_error(Stripe::APIConnectionError)
        expect(user.reload.plan).to eq("PRO Forever PayHere")

        user.update!(plan: "PRO Forever")
        deliver("charge.refunded", refunded_charge)
        expect(user.reload.plan).to eq("PRO Forever")
      end

      it "ignores refunds of other payments" do
        allow(Stripe::Checkout::Session).to receive(:list).with(payment_intent: "pi_sub", limit: 1).and_return(double(data: []))
        allow(Stripe::InvoicePayment).to receive(:list).and_return(double(data: []))
        deliver("charge.refunded", { id: "ch_sub", object: "charge", payment_intent: "pi_sub" })
        deliver("charge.refunded", { id: "ch_old", object: "charge", payment_intent: nil })
        expect(user.reload.plan).to eq("PRO Forever PayHere")
      end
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
