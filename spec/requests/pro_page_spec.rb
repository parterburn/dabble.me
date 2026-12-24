# frozen_string_literal: true

require "rails_helper"

# /subscribe for an account that already has PRO (welcome/pro_subscribed).
RSpec.describe "The PRO page", type: :request do
  let(:user) { create(:user, plan: "PRO Yearly PayHere", frequency: %w[Mon Wed]) }

  before { sign_in user }

  def write(date, body = "Three little words")
    Entry.create!(user: user, date: date, body: body)
  end

  it "counts the person's own journal, and nobody else's" do
    today = Time.now.in_time_zone(user.send_timezone).to_date
    first = today.prev_year(2)
    write(first)
    write(today.prev_day)
    Entry.create!(user: create(:user), date: today, body: "Someone else's day")

    get subscribe_path

    page = Capybara.string(response.body)
    expect(page).to have_css("h1", text: "Everything is unlocked.")
    expect(page.all("dl dd").map(&:text)).to eq(%w[2 6])
    expect(response.body).to include("since #{first.strftime('%B %Y')}", "1 past entry from #{today.strftime('%B %-d')}")
    expect(page).to have_link("Manage billing through Stripe", href: billing_path)
    expect(response.body).to include("Now Mon and Wed at")
    expect(page).to have_no_link(href: group_entries_path("photos"))
  end

  it "shows the newest photos, linked to their days" do
    4.times { |i| write(Date.new(2026, 1, i + 1)).update_columns(image: "photo#{i}.jpg") }

    get subscribe_path

    page = Capybara.string(response.body)
    expect(page.all("a[href^='/entries/2026/1/'] img").size).to eq(3)
    expect(page).to have_link(href: group_entries_path("photos"))
  end

  it "works for an empty journal" do
    get subscribe_path

    expect(response).to have_http_status(:ok)
    page = Capybara.string(response.body)
    expect(page).to have_no_css("dl")
    expect(page).to have_no_text("Rewind", exact: true)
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

  it "leaves the iPhone app out on Android" do
    get subscribe_path, headers: { "User-Agent" => "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/140.0 Mobile Safari/537.36" }
    expect(response.body).not_to include("Get the app")
  end
end
