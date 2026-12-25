# frozen_string_literal: true

require "rails_helper"

# What a phone calls dabble.me when it's added to the Home Screen.
RSpec.describe "The Home Screen name", type: :request do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }

  def names
    page = Nokogiri::HTML(response.body)
    [page.at_css("title").text] +
      ["[name=apple-mobile-web-app-title]", "[name=application-name]", "[property='og:title']"].map { |tag| page.at_css("meta#{tag}")["content"] }
  end

  it "is Dabble me. on Today, before the first entry and after" do
    sign_in user
    get today_path
    expect(names).to eq(["Dabble me."] * 4)

    FactoryBot.create(:entry, user: user, date: 3.days.ago.to_date)
    get today_path
    expect(names).to eq(["Dabble me."] * 4)
  end

  it "is Dabble me. from any other page, whose title says what it is" do
    sign_in user
    get search_path
    expect(names).to eq(["Search — Dabble me.", "Dabble me.", "Dabble me.", "Search — Dabble me."])
  end

  # Browsers that keep to the standard pass over a manifest sent as plain text.
  it "comes with a manifest sent as one" do
    get "/site.webmanifest"
    expect(response.media_type).to eq("application/manifest+json")
  end
end
