# frozen_string_literal: true

require "rails_helper"

# The Calendar's left and right arrow keys (pages/entries/calendar.js).
RSpec.describe "The Calendar's arrow keys", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:this_month) { Time.current.in_time_zone(user.send_timezone).to_date.tomorrow.beginning_of_month } # tomorrow can be written

  before do
    FactoryBot.create(:entry, user: user, date: this_month.prev_year(2))
    sign_in user
    visit entries_calendar_path(day: this_month.strftime("%Y-%m"))
  end

  def press(*keys, on: "body")
    find(on).send_keys(*keys)
  end

  def have_month(month)
    have_css("#calendar:not([aria-busy]) caption", text: month.strftime("%B %Y"), visible: :all)
  end

  # How many months the page has asked for.
  def months_asked_for
    page.evaluate_script("performance.getEntriesByType('resource').filter(function(file) { return file.name.includes('/entries/calendar?day='); }).length")
  end

  it "go a month back or on, past several at once, and stop at the last" do
    press(:right)
    press(:left)
    expect(page).to have_month(this_month.prev_month)
    expect(page).to have_current_path(entries_calendar_path(day: this_month.prev_month.strftime("%Y-%m")))

    press(:left, :left, :left, :right)
    expect(find("#calendar-month").value).to eq this_month.prev_month(3).strftime("%m") # before it's here
    expect(page).to have_month(this_month.prev_month(3))
    expect(months_asked_for).to eq 2
  end

  it "go back from past the last month, which the menus can get to" do
    visit entries_calendar_path(day: this_month.next_month(3).strftime("%Y-%m"))
    press(:right)
    press(:left)
    expect(page).to have_month(this_month.next_month(2))
  end

  it "go to a year that isn't in the menu yet, as the arrows beside it do" do
    first = this_month.prev_year(2).beginning_of_year
    visit entries_calendar_path(day: first.strftime("%Y-%m"))
    expect(page).to have_no_css("#calendar-year option", text: first.year - 1)
    press(:left)
    expect(page).to have_month(first.prev_month)
  end

  it "leave the menus, and other shortcuts, alone" do
    press([:shift, :left])
    find("#calendar-year").send_keys(:left)
    sleep 0.4
    expect(page).to have_month(this_month)
    expect(months_asked_for).to eq 0
  end
end
