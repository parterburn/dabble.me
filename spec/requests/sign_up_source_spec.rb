# frozen_string_literal: true

require "rails_helper"

# Where web sign-ups come from (SignUpSource): remembered from the first page a visitor opens,
# saved on the account they make.
RSpec.describe "Sign-up source", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  around { |example| perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob) { example.run } }

  let(:email) { "new@example.com" }
  let(:account) { User.find_by!(email: email) }

  def visit_from(path, referer = nil)
    get path, headers: { "Referer" => referer }.compact
  end

  def sign_up_by_code(params = {})
    post email_codes_path, params: { user: { email: email } }
    code = ActionMailer::Base.deliveries.last.subject[/\A\d{6}/]
    post verify_email_code_path, params: { code: code, **params }
  end

  def sign_up_by_password(path = user_registration_path)
    password = "correct-horse-battery"
    post path, params: { user: { email: email, password: password, password_confirmation: password } }
  end

  it "saves the site that sent them and the page they landed on" do
    visit_from "/day-one-alternative", "https://www.google.co.uk/search?q=private+words"
    visit_from "/users/sign_up", "http://www.example.com/day-one-alternative"
    sign_up_by_code

    expect(account).to have_attributes(referrer: "google", signup_landing_page: "/day-one-alternative", signup_campaign: nil)
  end

  it "saves it for sign-ups by password too" do
    visit_from "/", "https://news.ycombinator.com/"
    sign_up_by_password

    expect(account).to have_attributes(referrer: "hackernews", signup_landing_page: "/")
  end

  it "takes a link's own tags over the referring site" do
    visit_from "/?utm_source=github&utm_campaign=cta_top", "https://www.reddit.com/"
    sign_up_by_code
    expect(account).to have_attributes(referrer: "github", signup_campaign: "cta_top")
  end

  it "takes ?ref= first, even on the sign-up request of a browser with no cookie" do
    sign_up_by_password "#{user_registration_path}?ref=friend&utm_source=github"
    expect(account).to have_attributes(referrer: "friend", signup_landing_page: nil)
  end

  it "keeps the first source, but lets a named one replace direct" do
    visit_from "/"
    visit_from "/support", "https://t.co/abc"
    visit_from "/", "https://www.bing.com/"
    sign_up_by_code
    expect(account).to have_attributes(referrer: "x", signup_landing_page: "/support")
  end

  it "calls a visit with no referring site direct, and one with no cookie nothing" do
    visit_from "/privacy"
    sign_up_by_code
    expect(account.referrer).to eq("direct")

    reset!
    post user_registration_path, params: { user: { email: "other@example.com", password: "correct-horse-battery" } }
    expect(User.find_by!(email: "other@example.com").referrer).to be_nil
  end

  it "forgets after 30 days" do
    visit_from "/", "https://www.google.com/"
    travel 31.days do
      sign_up_by_code
      expect(account.referrer).to be_nil
    end
  end

  it "never keeps the code or token in an address" do
    visit_from "/gift/secret-code", "https://example.org/private/page?token=1"
    sign_up_by_code
    expect(account).to have_attributes(referrer: "example.org", signup_landing_page: "/gift/:code")
  end

  it "survives odd tags and referring addresses" do
    visit_from "/?ref[]=a&utm_source=#{CGI.escape("<b>Some Blog!</b>#{'x' * 100}")}", "http://bad host/%%"
    expect(response).to have_http_status(:ok)
    sign_up_by_code
    expect(account.referrer).to match(/\Ab-some-blog-b-x+\z/)
    expect(account.referrer.length).to be <= SignUpSource::MAX_LENGTH
  end

  it "leaves an existing account alone, and sets no cookie once signed in" do
    user = create(:user, email: email, referrer: "friend")
    visit_from "/", "https://www.google.com/"
    sign_up_by_code
    expect(user.reload.referrer).to eq("friend")

    reset!
    sign_in user
    get "/support"
    expect(cookies[SignUpSource::COOKIE]).to be_blank
  end

  it "records no source for app sign-ups" do
    MobileApp.ensure_application!
    post "/api/v1/registration", params: { email: email, password: "a-good-password" }, as: :json
    expect(account.referrer).to be_nil
  end

  {
    "https://mail.google.com/mail/u/0" => "email",
    "android-app://com.google.android.gm/" => "email",
    "https://l.facebook.com/l.php" => "facebook",
    "https://old.reddit.com/r/journaling" => "reddit",
    "https://chatgpt.com/" => "chatgpt",
    "https://claude.ai/chat" => "claude",
    "https://google.com.evil.example/" => "google.com.evil.example",
    "https://notdabble.example/" => "notdabble.example"
  }.each do |referer, source|
    it "calls #{referer} #{source}" do
      visit_from "/", referer
      sign_up_by_code
      expect(account.referrer).to eq(source)
    end
  end
end
