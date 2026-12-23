# frozen_string_literal: true

require "rails_helper"

# A PRO renewal Stripe can't charge (FailedPayment): the emails, the notices and the payment link.
RSpec.describe "Failed PRO renewals", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) do
    create(:user, email: "payer@example.com", plan: "PRO Yearly PayHere", stripe_id: "cus_fail",
                  frequency: %w[Mon Tue], send_timezone: "Mountain Time (US & Canada)")
  end
  let(:pay_page) { "https://invoice.stripe.com/i/acct_1/live_abc?s=ap" }

  before do
    allow(Stripe::Customer).to receive(:update)
    user
    ActionMailer::Base.deliveries.clear
    allow(Stripe::Subscription).to receive(:list).and_return([])
  end

  def deliver(type, object)
    StripeEvent.instrument(Stripe::Event.construct_from({ id: "evt_#{SecureRandom.hex(4)}", type: type, data: { object: object } }))
  end

  def fail_payment(try: 1, **attrs)
    deliver("invoice.payment_failed", {
      id: "in_renewal", customer: "cus_fail", billing_reason: "subscription_cycle", attempt_count: try,
      next_payment_attempt: Time.utc(2026, 12, 27, 3).to_i, hosted_invoice_url: pay_page
    }.merge(attrs))
    user.reload
  end

  def pay(id: "in_renewal")
    deliver("invoice.payment_succeeded", {
      id: id, customer: "cus_fail", amount_paid: 4000, customer_email: user.email,
      lines: { data: [{ plan: { interval: "year" }, metadata: {} }] }
    })
    user.reload
  end

  def cancel(reason: "payment_failed", invoice: "in_renewal")
    deliver("customer.subscription.deleted", { id: "sub_fail", customer: "cus_fail", latest_invoice: invoice,
                                               cancellation_details: { reason: reason } })
    user.reload
  end

  def both_parts(mail)
    [mail.html_part, mail.text_part].map { |part| part.body.decoded }
  end

  def pay_link
    failed_payment_path(token: user.failed_payment_token)
  end

  describe "the emails" do
    it "sends one at the first failure and one before the last try, however often Stripe reports them" do
      expect { 2.times { fail_payment(try: 1) } }.to have_enqueued_mail(UserMailer, :payment_failed).with(user, last_try: false).once
      expect { [2, 3].each { |try| fail_payment(try: try) } }.not_to have_enqueued_mail(UserMailer, :payment_failed)
      expect { 2.times { fail_payment(try: 4) } }.to have_enqueued_mail(UserMailer, :payment_failed).with(user, last_try: true).once
      expect { fail_payment(try: 5, next_payment_attempt: nil) }.not_to have_enqueued_mail(UserMailer, :payment_failed)
    end

    it "sends one that couldn't be queued when Stripe delivers the event again" do
      { 1 => false, 4 => true }.each do |try, last_try|
        allow(UserMailer).to receive(:payment_failed).and_raise(RedisClient::CannotConnectError)
        expect { fail_payment(try: try) }.to raise_error(RedisClient::CannotConnectError)
        allow(UserMailer).to receive(:payment_failed).and_call_original
        expect { fail_payment(try: try) }.to have_enqueued_mail(UserMailer, :payment_failed).with(user, last_try: last_try)
      end
    end

    it "isn't cleared by an earlier invoice's payment" do
      fail_payment
      pay(id: "in_earlier")
      expect(user).to be_payment_failed
    end

    it "starts over for a later renewal" do
      fail_payment(try: 4)
      pay
      expect { fail_payment(id: "in_next") }.to have_enqueued_mail(UserMailer, :payment_failed).with(user, last_try: false)
      expect(user.payment_last_try_at).to be_nil
    end

    it "says PRO is still on, with a link that needs no login" do
      fail_payment
      mail = UserMailer.payment_failed(user)

      expect(mail.subject).to eq("Your Dabble Me payment didn't go through")
      expect(mail.to).to eq(["payer@example.com"])
      expect(both_parts(mail)).to all(include("You still have PRO", "/billing/pay?token=", "Paul Arterburn"))
    end

    it "gives the day PRO ends, where they live, before the last try" do
      fail_payment(try: 4)
      mail = UserMailer.payment_failed(user, last_try: true)

      expect(mail.subject).to eq("Your Dabble Me PRO ends Saturday, December 26 unless it's paid")
      expect(both_parts(mail)).to all(include("one last time on Saturday, December 26", "before then", "Your entries are safe"))
    end

    it "isn't sent if the payment went through while it waited" do
      fail_payment
      pay
      expect(UserMailer.payment_failed(user).message).to be_a(ActionMailer::Base::NullMail)
    end
  end

  describe "what doesn't count as a failed renewal" do
    it "ignores a first payment, an invoice already paid, and accounts Stripe doesn't bill" do
      expect(fail_payment(billing_reason: "subscription_create")).not_to be_payment_failed

      pay
      expect(fail_payment).not_to be_payment_failed

      ["PRO Forever PayHere", "PRO Yearly Apple", "Free"].each do |plan|
        user.update_columns(plan: plan)
        expect(fail_payment(id: "in_other")).not_to be_payment_failed
      end
      expect(UserMailer.deliveries).to be_empty
    end

    it "stops showing once the account has Lifetime, or a month on if its ending never reached us" do
      fail_payment
      expect(user).to be_payment_failed
      travel_to(31.days.from_now) { expect(user).not_to be_payment_failed }

      user.update_columns(plan: "PRO Forever PayHere")
      expect(user).not_to be_payment_failed
    end
  end

  describe "while Stripe retries" do
    it "keeps PRO past the daily expired-plan check, then ends it with an email that says why" do
      create(:payment, user: user, amount: 40, date: 380.days.ago)
      fail_payment
      UserDowngradeExpiredWorker.new.perform
      expect(user.reload.plan).to eq("PRO Yearly PayHere")
      expect(ActionMailer::Base.deliveries).to be_empty

      cancel
      expect(user.plan).to eq("Free")
      expect(user.payment_failed_at).to be_nil
      mail = ActionMailer::Base.deliveries.sole
      expect(mail.subject).to eq("Your Dabble Me PRO has ended: the payment didn't go through")
      expect(both_parts(mail)).to all(include("the payment never went through", "Your entries are all still here", "/subscribe"))
    end

    it "clears when the subscription is cancelled for another reason, without the email" do
      fail_payment
      cancel(reason: "cancellation_requested")
      expect(user.payment_failed_at).to be_nil
      expect(ActionMailer::Base.deliveries).to be_empty

      # Stripe delivers an earlier failure again.
      expect { fail_payment }.not_to have_enqueued_mail(UserMailer, :payment_failed)
      expect(user).not_to be_payment_failed
    end

    it "stays when another, earlier subscription is what ended" do
      fail_payment
      cancel(reason: "cancellation_requested", invoice: "in_older")
      expect(user).to be_payment_failed
      expect(user.payment_failed_invoice_id).to eq("in_renewal")
    end
  end

  describe "the payment link" do
    it "opens Stripe's page for the invoice without a login" do
      fail_payment
      get pay_link
      expect(response).to redirect_to(pay_page)
    end

    it "says there's nothing to pay once it's paid" do
      fail_payment
      pay
      get pay_link
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Nothing to pay")
    end

    it "offers a new subscription, not the old invoice, once PRO has ended" do
      fail_payment
      cancel
      get pay_link
      expect(response.body).to include("Your PRO subscription has ended", subscribe_path)
      expect(response.body).not_to include("invoice.stripe.com")
    end

    it "turns away a token that isn't one of ours" do
      get failed_payment_path(token: user.email_settings_token)
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  describe "the notices" do
    it "shows on the site only while the payment is unpaid" do
      sign_in user
      get security_path
      expect(response.body).not_to include("/billing/pay")

      fail_payment
      get security_path
      expect(response.body).to include("Your PRO payment didn&#39;t go through.", "/billing/pay?token=")

      pay
      get security_path
      expect(response.body).not_to include("/billing/pay")
    end

    it "goes in the daily email" do
      expect(both_parts(EntryMailer.send_entry(user, nil))).to all(satisfy { |body| body.exclude?("/billing/pay") })

      fail_payment(try: 4)
      bodies = both_parts(EntryMailer.send_entry(user, nil))
      expect(bodies).to all(include("PRO ends Saturday, December 26 unless it", "/billing/pay?token="))
    end

    it "goes to the app" do
      token = Doorkeeper::AccessToken.create!(application: MobileApp.ensure_application!, resource_owner_id: user.id, scopes: MobileApp::SCOPE)
      headers = { "Authorization" => "Bearer #{token.plaintext_token}" }
      get "/api/v1/me", headers: headers
      expect(response.parsed_body).to include("failed_payment" => nil)

      fail_payment
      get "/api/v1/me", headers: headers
      expect(response.parsed_body["failed_payment"]).to match(
        "notice" => "Your PRO payment didn't go through.", "url" => include("/billing/pay?token=")
      )
    end
  end
end
