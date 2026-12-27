# frozen_string_literal: true

require "rails_helper"

# Photos under their years, which come as they're scrolled to (photo_years.js).
RSpec.describe "Photos by year", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }

  before do
    stub_const("EntriesController::PHOTOS_AT_ONCE", 1)
    (2016..2026).each { |year| 20.times { |day| add_photo(Date.new(year, 1 + day / 7, day + 1)) } }
    sign_in user
  end

  after { page.current_window.resize_to(1400, 1400) }

  def add_photo(date)
    FactoryBot.create(:entry, user: user, date: date, body: "A day out").update_columns(image: "photo.jpg")
  end

  def photos_in(year)
    "#photos-#{year} a.s-photo-grid__photo"
  end

  def page_height
    page.evaluate_script("document.documentElement.scrollHeight")
  end

  # How far a year's heading is from the top of the window.
  def top_of(year)
    page.evaluate_script("document.querySelector('#photos-#{year} h2').getBoundingClientRect().top")
  end

  it "goes to a year from the menu on a phone, and fills it in without moving the page" do
    page.current_window.resize_to(390, 844)
    visit group_entries_path("photos")
    expect(page).to have_css(photos_in(2026), count: 20)
    height = page_height

    find("summary", text: "Years").click
    click_link "2018 20"
    expect(page).to have_css(photos_in(2018), count: 20)
    expect(page).to have_no_css("details[open]")
    expect(page).to have_css(".j-photos-to-come", minimum: 1)
    expect(page).to have_no_css(photos_in(2023))
    expect(top_of(2018)).to be_within(1).of(0)
    expect(page_height).to eq height
    expect(all("#photos-2018 h3").map(&:text)).to eq %w[March February January]
  end

  it "marks the year being looked at down the side of a computer, and goes to one" do
    page.current_window.resize_to(1280, 900)
    visit group_entries_path("photos")
    expect(page).to have_css(".s-side-nav a[aria-current=true]", text: "2026")

    find(".s-side-nav a", text: "2019").click
    expect(page).to have_css(photos_in(2019), count: 20)
    expect(page).to have_css(".s-side-nav a[aria-current=true]", text: "2019", count: 1)
    expect(top_of(2019)).to be_within(1).of(64)
  end
end
