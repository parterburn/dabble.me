# frozen_string_literal: true

require "rails_helper"

RSpec.describe StripeSubscriptionReturns do
  include ActiveJob::TestHelper

  let(:user) { create(:user, plan: "PRO Yearly PayHere", stripe_id: "cus_sub") }
  let(:charge) { double(id: "ch_1", refunded: false, disputed: false, amount_refunded: 0) }
  let(:invoice) { invoice_with(subscription: "sub_1") }

  before do
    allow(Stripe::Customer).to receive(:update)
    allow(Stripe::Checkout::Session).to receive(:list).and_return(double(data: []))
    allow(Stripe::InvoicePayment).to receive(:list)
      .with(payment: { type: "payment_intent", payment_intent: "pi_1" }, limit: 1).and_return(double(data: [double(invoice: "in_1")]))
    allow(Stripe::Invoice).to receive(:retrieve).with("in_1") { invoice }
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(double(latest_charge: charge))
    allow(Stripe::Subscription).to receive_messages(retrieve: double(status: "active"), cancel: true, list: double(data: []))
  end

  # After the stubs above: creating the user tells Stripe.
  let!(:payment) { pay(40, 10.days.ago, stripe_invoice_id: "in_1") }

  def invoice_with(subscription:)
    Stripe::Invoice.construct_from({
      id: "in_1", customer: "cus_sub", created: 10.days.ago.to_i, status_transitions: { paid_at: 10.days.ago.to_i },
      parent: subscription && { subscription_details: { subscription: subscription } }
    })
  end

  def pay(amount, date, frequency: "Yearly", **attrs)
    create(:payment, user: user, amount: amount, date: date.to_date, comments: "Stripe #{frequency} from #{user.email}", **attrs)
  end

  def deliver(type)
    object = { id: "obj_1", payment_intent: "pi_1" }
    StripeEvent.instrument(Stripe::Event.construct_from({ id: "evt_#{SecureRandom.hex(4)}", type: type, data: { object: object } }))
  end

  def refund!
    allow(charge).to receive(:refunded).and_return(true)
    deliver("charge.refunded")
  end

  def dispute!(status)
    allow(charge).to receive(:disputed).and_return(true)
    allow(Stripe::Dispute).to receive(:list).with(charge: "ch_1").and_return(double(data: [double(status: status)]))
    deliver("charge.dispute.closed")
  end

  describe "a full refund" do
    it "cancels the subscription, ends PRO with an email, and drops the payment to $0" do
      expect { refund! }.to have_enqueued_mail(UserMailer, :downgraded)
      expect(user.reload.plan).to eq("Free")
      expect(Stripe::Subscription).to have_received(:cancel).with("sub_1")
      expect(payment.reload).to have_attributes(amount: 0, comments: end_with("(refunded or disputed)"))
    end

    it "changes nothing more when Stripe sends it again" do
      refund!
      allow(Stripe::Subscription).to receive(:retrieve).and_return(double(status: "canceled"))
      expect { refund! }.not_to have_enqueued_mail(UserMailer, :downgraded)
      expect(Stripe::Subscription).to have_received(:cancel).once
      expect(payment.reload.comments.scan("refunded").size).to eq(1)
    end

    it "ends nothing when they've paid since" do
      pay(40, 2.days.ago)
      expect { refund! }.not_to have_enqueued_mail(UserMailer, :downgraded)
      expect(user.reload.plan).to eq("PRO Yearly PayHere")
      expect(Stripe::Subscription).not_to have_received(:cancel)
      expect(payment.reload.amount).to eq(0)
    end

    it "ends PRO for a renewal, once the year before it is over" do
      pay(40, 375.days.ago)
      refund!
      expect(user.reload.plan).to eq("Free")
    end

    it "cancels a second subscription but keeps PRO while an earlier payment still covers it" do
      pay(40, 100.days.ago)
      refund!
      expect(Stripe::Subscription).to have_received(:cancel).with("sub_1")
      expect(user.reload.plan).to eq("PRO Yearly PayHere")
    end

    it "finds a payment recorded without its invoice" do
      payment.update!(stripe_invoice_id: nil)
      refund!
      expect(user.reload.plan).to eq("Free")
      expect(payment.reload.amount).to eq(0)
    end

    it "leaves Lifetime on" do
      user.update!(plan: "PRO Forever PayHere")
      refund!
      expect(user.reload.plan).to eq("PRO Forever PayHere")
    end
  end

  it "ignores a partial refund" do
    allow(charge).to receive(:amount_refunded).and_return(500)
    deliver("charge.refunded")
    expect(user.reload.plan).to eq("PRO Yearly PayHere")
    expect(payment.reload.amount).to eq(40)
  end

  it "ignores a payment that wasn't for a subscription" do
    allow(Stripe::Invoice).to receive(:retrieve).and_return(invoice_with(subscription: nil))
    refund!
    expect(user.reload.plan).to eq("PRO Yearly PayHere")
  end

  describe "a dispute" do
    it "cancels the subscription and ends PRO when it's lost, without an email" do
      expect { dispute!("lost") }.not_to have_enqueued_mail(UserMailer, :downgraded)
      expect(user.reload.plan).to eq("Free")
      expect(Stripe::Subscription).to have_received(:cancel).with("sub_1")
      expect(payment.reload.amount).to eq(0)
    end

    it "cancels the subscription even when they've paid since, and leaves PRO for the time paid" do
      pay(40, 2.days.ago)
      dispute!("lost")
      expect(Stripe::Subscription).to have_received(:cancel).with("sub_1")
      expect(user.reload.plan).to eq("PRO Yearly PayHere")
    end

    %w[needs_response under_review won].each do |status|
      it "changes nothing while it's #{status}" do
        dispute!(status)
        expect(user.reload.plan).to eq("PRO Yearly PayHere")
        expect(Stripe::Subscription).not_to have_received(:cancel)
        expect(payment.reload.amount).to eq(40)
      end
    end
  end
end
