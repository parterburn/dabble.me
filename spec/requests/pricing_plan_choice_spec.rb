# frozen_string_literal: true

require "rails_helper"

# A plan picked on the pricing page while signed out goes through signing up (or in) and straight
# on to Stripe checkout for it (RegistrationsController#new, PaymentsController#chosen_plan).
RSpec.describe "Picking a plan before signing in", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "a-long-test-password" }
  let(:stripe_url) { "https://checkout.stripe.com/x" }
  let(:checkouts) { [] }

  around do |example|
    with_env("STRIPE_LIFETIME_PRICE" => "price_life", "STRIPE_YEARLY_PLAN" => "price_year", "STRIPE_MONTHLY_PLAN" => "price_month") do
      perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob) { example.run }
    end
  end

  before do
    ActionMailer::Base.deliveries.clear
    allow(Stripe::Price).to receive(:retrieve).and_return(double(unit_amount: 9900))
    allow(Stripe::Checkout::Session).to receive(:create) do |params|
      checkouts << params
      double(url: stripe_url)
    end
  end

  def send_code(email, intent: "sign_up")
    post email_codes_path, params: { user: { email: email }, intent: intent }
  end

  def enter_code
    code = ActionMailer::Base.deliveries.last.text_part.body.to_s[/\b\d{6}\b/]
    post verify_email_code_path, params: { code: code }
  end

  it "shows signed-out visitors every plan, and the free start" do
    get subscribe_path

    page = Capybara.string(response.body)
    expect(page).to have_link("$40/year", href: new_user_registration_path(plan: "yearly"))
    expect(page).to have_link("$4/month", href: new_user_registration_path(plan: "monthly"))
    expect(page).to have_link("Get Lifetime for $99", href: new_user_registration_path(plan: "lifetime"))
    expect(page).to have_link("Free Forever", href: new_user_registration_path)
    expect(response.body).not_to include("Already have an account?")
    expect(page).to have_text("Our Free Forever plan starts with a 2-week trial of PRO (no credit card required).", normalize_ws: true)
  end

  { "yearly" => ["price_year", "PRO yearly, $40 a year"],
    "monthly" => ["price_month", "PRO monthly, $4 a month"],
    "lifetime" => ["price_life", "PRO for life, $99 paid once"] }.each do |plan, (price, summary)|
    it "takes a new account from #{plan} to its checkout, on the trial until it pays" do
      get new_user_registration_path(plan: plan)
      expect(response.body).to include(summary)
      expect(response.body).not_to include("No card needed")

      send_code("new@example.com")
      enter_code
      expect(response).to redirect_to(chosen_plan_path(plan))
      follow_redirect!

      expect(response).to redirect_to(stripe_url)
      expect(checkouts.sole).to include(line_items: [{ price: price, quantity: 1 }], cancel_url: subscribe_url)
      expect(User.find_by!(email: "new@example.com")).to be_trial_pro
    end
  end

  it "takes an existing account there too, by emailed code or by password" do
    user = create(:user, plan: "Free", password: password, email_verified_at: Time.current)

    get new_user_registration_path(plan: "yearly")
    send_code(user.email)
    enter_code
    expect(response).to redirect_to(chosen_plan_path("yearly"))

    sign_out user
    reset!
    get new_user_registration_path(plan: "lifetime")
    send_code(user.email)
    post user_session_path, params: { user: { email: user.email, password: password }, from_code: "1" }
    expect(response).to redirect_to(chosen_plan_path("lifetime"))
  end

  it "takes an account with two-factor there after its authenticator code" do
    user = create(:user, plan: "Free", password: password, email_verified_at: Time.current)
    user.generate_otp_secret
    user.update!(otp_enabled: true, otp_enabled_on: Time.current)

    get new_user_registration_path(plan: "yearly")
    send_code(user.email)
    enter_code
    challenge = Rack::Utils.parse_query(URI(response.location).query)["challenge"]
    put user_otp_credential_path, params: { challenge: challenge, token: ROTP::TOTP.new(user.reload.otp_auth_secret).now }

    expect(response).to redirect_to(chosen_plan_path("yearly"))
  end

  it "keeps the plan when the email is changed or refused, and forgets it on the way to a free start" do
    get new_user_registration_path(plan: "yearly")
    get new_user_registration_path(email: "typo@example.com")
    expect(response.body).to include("PRO yearly, $40 a year")

    get new_user_registration_path
    expect(response.body).to include("Create your free account")
    send_code("free@example.com")
    enter_code
    expect(response).not_to redirect_to(chosen_plan_path("yearly"))
    expect(checkouts).to be_empty
  end

  it "ignores a plan that isn't one" do
    get new_user_registration_path(plan: "//evil.example")
    expect(session["user_return_to"]).to be_nil
    expect(response.body).to include("Create your free account")
  end

  it "shows an account that already pays its PRO page, not a second subscription" do
    sign_in create(:user, plan: "PRO Yearly PayHere")
    get chosen_plan_path("monthly")
    expect(response).to redirect_to(subscribe_path)
    expect(checkouts).to be_empty
  end

  it "asks a signed-out visitor to sign in first" do
    get chosen_plan_path("yearly")
    expect(response).to redirect_to(new_user_session_path)
    expect(checkouts).to be_empty
  end
end
