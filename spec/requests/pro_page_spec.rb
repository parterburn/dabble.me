# frozen_string_literal: true

require "rails_helper"

# /subscribe for an account that already has PRO (welcome/pro_subscribed).
RSpec.describe "The PRO page", type: :request do
  let(:user) { create(:user, plan: "PRO Yearly PayHere", frequency: %w[Mon Wed]) }

  before { sign_in user }

  def write(date, body = "Three little words")
    Entry.create!(user: user, date: date, body: body)
  end

  it "links to the features, with details from the person's own journal" do
    today = Time.now.in_time_zone(user.send_timezone).to_date
    write(today.prev_year(2)).update_columns(image: "photo.jpg")
    Entry.create!(user: create(:user), date: today.prev_year(1), body: "Someone else's day")

    get subscribe_path

    page = Capybara.string(response.body)
    expect(page).to have_css("h1", text: "Everything is unlocked.")
    expect(page).to have_link("Manage billing", href: billing_path)
    expect(response.body).to include("1 past entry from #{today.strftime('%B %-d')}", "Now Mon and Wed at")
    expect(page).to have_link(href: rewind_path(today.year - 2))
    expect(page).to have_link(href: group_entries_path("photos"))
    expect(page).to have_link("Templates", href: entry_templates_path)
  end

  it "shows Apple's badge with the trademark line its rules ask for" do
    get subscribe_path

    expect(Capybara.string(response.body)).to have_css("a[href='#{ApplicationHelper::IOS_APP_STORE_URL}'] img[alt='Download on the App Store']")
    expect(response.body).to include("trademarks of Apple Inc.")
  end

  it "works for an empty journal" do
    get subscribe_path

    expect(response).to have_http_status(:ok)
    page = Capybara.string(response.body)
    expect(page.find(".tw")).to have_no_text("Rewind")
    expect(page).to have_no_link(href: group_entries_path("photos"))
    expect(page).to have_link(href: new_entry_path)
  end

  it "has nothing to cancel on Lifetime, a gift for life, or a free PRO account" do
    { "PRO Forever PayHere" => ["PRO Lifetime", "See your receipts"],
      Gift::LIFETIME_PLAN => ["Your gift of PRO is yours for life."],
      "PRO" => ["Your PRO account is on the house."] }.each do |plan, text|
      user.update_column(:plan, plan)
      get subscribe_path
      expect(response.body).to include(*text)
      expect(response.body).not_to include("Manage billing")
    end
  end

  it "tells a Lifetime account whose App Store subscription still renews to cancel it" do
    user.update_column(:plan, "PRO Forever PayHere")
    allow(AppStore::Entitlement).to receive(:subscription_to_cancel).and_return(AppleSubscription.new)

    get subscribe_path

    expect(response.body).to include("your App Store subscription still renews")
    expect(response.body).not_to include("Nothing to renew or cancel")
  end

  it "is where /billing leads without a plan to manage, with no banner" do
    user.update_column(:plan, "Free")

    get billing_path

    expect(response).to redirect_to(subscribe_path)
    expect(flash).to be_empty
  end

  it "leaves the iPhone app out on Android" do
    get subscribe_path, headers: { "User-Agent" => "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/140.0 Mobile Safari/537.36" }
    expect(response.body).not_to include("Download on the App Store")
  end
end
