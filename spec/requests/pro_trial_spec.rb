# frozen_string_literal: true

require "rails_helper"

# Two weeks of PRO for web sign-ups (ProTrial): who gets it, the reminder, and the drop to Free.
RSpec.describe "PRO trial for web sign-ups", type: :request do
  include ActiveSupport::Testing::TimeHelpers
  include ActiveJob::TestHelper

  around { |example| perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob) { example.run } }

  before { ActionMailer::Base.deliveries.clear }

  let(:password) { "a long password" }
  let!(:mobile_app) { MobileApp.ensure_application! }

  def trial_user(ends_at: ProTrial::LENGTH.from_now, **attrs)
    create(:user, plan: ProTrial::PLAN, pro_trial_ends_at: ends_at, frequency: User::EMAIL_DAYS, **attrs)
  end

  def subjects
    ActionMailer::Base.deliveries.map(&:subject)
  end

  describe "signing up" do
    it "starts a web password sign-up on two weeks of PRO with an email every day" do
      post user_registration_path, params: { user: { email: "new@example.com", password: password, password_confirmation: password } }

      user = User.find_by(email: "new@example.com")
      expect(user.plan).to eq(ProTrial::PLAN)
      expect(user).to be_is_pro
      expect(user).to be_trial_pro
      expect(user.pro_trial_ends_at).to be_within(1.minute).of(14.days.from_now)
      expect(user.frequency).to eq(User::EMAIL_DAYS)
      expect(user.payments).to be_empty
      expect(flash[:notice]).to include("You have PRO free until")

      welcome = ActionMailer::Base.deliveries.find { |m| m.subject == "Let's write your first Dabble Me entry" }
      expect(welcome.text_part.body.to_s).to include("For your first two weeks you have Dabble Me PRO, free")
      expect(welcome.text_part.body.to_s).not_to include("As a free user")
    end

    it "starts a web email-code sign-up on the trial" do
      post email_codes_path, params: { user: { email: "coded@example.com" } }
      code = ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]
      post verify_email_code_path, params: { code: code }

      user = User.find_by(email: "coded@example.com")
      expect(user).to be_trial_pro
      expect(user.frequency).to eq(User::EMAIL_DAYS)
      expect(flash[:notice]).to include("You have PRO free until")
    end

    it "leaves an app sign-up on Free (the App Store has its own trial)" do
      post "/api/v1/registration", params: { email: "app@example.com", password: "a-good-password" }, as: :json

      user = User.find_by(email: "app@example.com")
      expect(user.plan).to eq("Free")
      expect(user.pro_trial_ends_at).to be_nil
      expect(user.frequency).to eq(["Sun"])
    end

    it "gives a gift sign-up its gift, not a trial" do
      previous = ENV.fetch("GIFT_CODES", nil)
      ENV["GIFT_CODES"] = "family2026"
      post user_registration_path, params: { gift_code: "family2026",
                                             user: { email: "gifted@example.com", password: password, password_confirmation: password } }

      user = User.find_by(email: "gifted@example.com")
      expect(user.plan).to eq(Gift::PLAN)
      expect(user.pro_trial_ends_at).to be_nil
    ensure
      ENV["GIFT_CODES"] = previous
    end

    it "mentions the trial on the sign-up page" do
      get new_user_registration_path
      expect(response.body).to include("Your first two weeks include PRO")
    end
  end

  describe "while it runs" do
    it "is kept out of paid PRO counts and revenue" do
      trial_user

      expect(User.paid_pro).to be_empty
      expect(RevenueMetrics.current.subscribers).to be_empty
      expect(User.trialing.pro_only.count).to eq(1)
    end

    it "leaves trials out of the sign-up funnel's upgrades and paid activity" do
      user = trial_user
      create(:entry, user: user)
      dashboard = Admin::Dashboard.new

      expect(dashboard.send(:live_funnel)).to include("signups" => 1, "upgraded" => 0)
      expect(dashboard.send(:live_active_count, 30, :pro)).to eq(0)
    end

    it "counts a trial that went on to pay as converted on Admin Stats" do
      trial_user
      create(:user, plan: "PRO Monthly PayHere", pro_trial_ends_at: 1.week.ago)

      inventory = Admin::Dashboard.new.inventory
      expect(inventory[:trialing]).to eq(1)
      expect(inventory[:trial_converted]).to eq(1)
      expect(inventory[:pro]).to eq(1)
    end

    it "shows the checkout buttons and the end date in Settings" do
      user = trial_user
      sign_in user

      get subscribe_path
      expect(response.body).to include(checkout_path(plan: "yearly"))
      expect(response.body).to include("Your PRO trial ends #{user.pro_trial_ends_on}.", "Pick a plan to keep PRO.")

      get edit_user_registration_path
      expect(response.body).to include("Your free trial runs until #{user.pro_trial_ends_on}")
    end

    it "lets a gift replace it" do
      user = trial_user
      expect(Gift.new("family2026").redeem!(user)).to be(true)
      expect(user.reload.plan).to eq(Gift::PLAN)
    end

    it "keeps a schedule paused during the trial paused when a gift replaces it" do
      user = trial_user(frequency: [], previous_frequency: User::EMAIL_DAYS)
      expect(Gift.new("family2026").redeem!(user)).to be(true)
      expect(user.reload.frequency).to eq([])
    end

    it "tells the app when it ends, and that it won't renew" do
      ends = 10.days.from_now.change(usec: 0)
      user = trial_user(ends_at: ends)
      token = Doorkeeper::AccessToken.create!(application: mobile_app, resource_owner_id: user.id, scopes: MobileApp::SCOPE)

      get "/api/v1/plan", headers: { "Authorization" => "Bearer #{token.plaintext_token}" }

      body = JSON.parse(response.body)
      expect(body["pro_source"]).to eq("web")
      expect(body["web_subscription"]).to eq("provider" => "Trial", "expires_at" => ends.iso8601, "will_renew" => false)
    end

    it "gives way to an App Store purchase at once, with a thank-you" do
      user = trial_user
      AppleSubscription.create!(user: user, original_transaction_id: "tx1", environment: "Sandbox",
                                product_id: AppStore::MONTHLY_PRODUCT_ID, status: 1, expires_at: 1.month.from_now,
                                ownership_type: "PURCHASED", state_signed_at: 1.minute.ago)

      AppStore::Entitlement.sync!(user.reload)

      expect(user.reload.plan).to eq("PRO Monthly Apple")
      expect(subjects).to include("Thanks for subscribing to Dabble Me PRO!")
    end

    it "keeps a schedule paused during the trial paused when PRO is bought" do
      user = trial_user(frequency: [], previous_frequency: User::EMAIL_DAYS)
      AppleSubscription.create!(user: user, original_transaction_id: "tx2", environment: "Sandbox",
                                product_id: AppStore::MONTHLY_PRODUCT_ID, status: 1, expires_at: 1.month.from_now,
                                ownership_type: "PURCHASED", state_signed_at: 1.minute.ago)

      AppStore::Entitlement.sync!(user.reload)

      expect(user.reload.plan).to eq("PRO Monthly Apple")
      expect(user.frequency).to eq([])
      expect(subjects).to include("Thanks for subscribing to Dabble Me PRO!")
    end
  end

  describe "the daily expiry check" do
    it "emails once, two days before the end" do
      due = trial_user(ends_at: 36.hours.from_now)
      later = trial_user(ends_at: 5.days.from_now)

      UserDowngradeExpiredWorker.new.perform
      UserDowngradeExpiredWorker.new.perform

      reminders = ActionMailer::Base.deliveries.select { |m| m.subject.start_with?("Your Dabble Me PRO trial ends") }
      expect(reminders.map(&:to).flatten).to eq([due.email])
      expect(reminders.first.text_part.body.to_s).to include("https://test/subscribe")
      expect(due.reload.pro_trial_reminded_at).to be_present
      expect(later.reload.pro_trial_reminded_at).to be_nil
      expect(due.reload).to be_trial_pro
    end

    it "tries the reminder again on the next run when it couldn't be sent" do
      user = trial_user(ends_at: 36.hours.from_now)
      allow(UserMailer).to receive(:pro_trial_ending).and_raise(Net::ReadTimeout)

      UserDowngradeExpiredWorker.new.perform
      expect(user.reload.pro_trial_reminded_at).to be_nil

      allow(UserMailer).to receive(:pro_trial_ending).and_call_original
      UserDowngradeExpiredWorker.new.perform
      expect(user.reload.pro_trial_reminded_at).to be_present
      expect(subjects.grep(/trial ends/).size).to eq(1)
    end

    it "sends no reminder to a trial replaced after the reminders were looked up" do
      user = trial_user(ends_at: 36.hours.from_now)
      stale = User.find(user.id)
      user.update!(plan: "PRO Yearly PayHere")
      due = double(find_each: nil)
      allow(due).to receive(:find_each).and_yield(stale)
      query = double(pro_only: double(not_deleted: double(where: double(where: due))))
      calls = 0
      allow(User).to receive(:trialing).and_wrap_original { |original| (calls += 1) == 1 ? query : original.call }

      UserDowngradeExpiredWorker.new.send(:remind_trials)

      expect(subjects.grep(/trial ends/)).to be_empty
      expect(user.reload.pro_trial_reminded_at).to be_nil
    end

    it "doesn't overwrite a gift redeemed after the expired trials were looked up" do
      user = trial_user(ends_at: 1.hour.ago)
      stale = User.find(user.id)
      Gift.new("family2026").redeem!(user)
      expired = double(find_each: nil)
      allow(expired).to receive(:find_each).and_yield(stale)
      allow(User).to receive(:trialing).and_return(double(pro_only: double(where: expired)))

      UserDowngradeExpiredWorker.new.send(:downgrade_trials)

      expect(user.reload.plan).to eq(Gift::PLAN)
    end

    it "offers Lifetime in the reminder only once it's on sale" do
      user = trial_user(ends_at: 36.hours.from_now)
      expect(UserMailer.pro_trial_ending(user).text_part.body.to_s).not_to include("Lifetime")

      stub_const("StripeLifetime", Module.new { def self.display_price = "$99" })
      body = UserMailer.pro_trial_ending(user).text_part.body.to_s
      expect(body).to include("PRO Lifetime is $99")
    end

    it "moves an ended trial to Free, cutting the email days to Sunday and keeping them for an upgrade" do
      user = trial_user(ends_at: 1.hour.ago, pro_trial_reminded_at: 2.days.ago)
      ActionMailer::Base.deliveries.clear

      UserDowngradeExpiredWorker.new.perform

      user.reload
      expect(user.plan).to eq("Free")
      expect(user.frequency).to eq(["Sun"])
      expect(user.previous_frequency).to eq(User::EMAIL_DAYS)
      # The reminder already said so: no second email.
      expect(subjects).to be_empty
    end

    it "says the trial ended when the reminder never went out" do
      user = trial_user(ends_at: 1.hour.ago)
      ActionMailer::Base.deliveries.clear

      UserDowngradeExpiredWorker.new.perform

      expect(user.reload.plan).to eq("Free")
      expect(subjects).to eq(["Your Dabble Me PRO trial has ended"])
    end

    it "disconnects AI connectors when the trial ends" do
      user = trial_user(ends_at: 1.hour.ago, pro_trial_reminded_at: 2.days.ago)
      connector = Doorkeeper::Application.create!(name: "Claude", redirect_uri: "https://claude.ai/api/mcp/auth_callback", scopes: "mcp:access")
      token = Doorkeeper::AccessToken.create!(application: connector, resource_owner_id: user.id, scopes: "mcp:access")

      UserDowngradeExpiredWorker.new.perform

      expect(token.reload.revoked_at).to be_present
    end

    it "leaves running trials and accounts that subscribed during the trial alone" do
      running = trial_user(ends_at: 5.days.from_now)
      subscribed = create(:user, plan: "PRO Yearly PayHere", pro_trial_ends_at: 1.day.ago)
      create(:payment, user: subscribed, amount: 40, date: 1.week.ago)

      UserDowngradeExpiredWorker.new.perform

      expect(running.reload).to be_trial_pro
      expect(subscribed.reload.plan).to eq("PRO Yearly PayHere")
    end
  end
end
