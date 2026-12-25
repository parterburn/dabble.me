# frozen_string_literal: true

require "rails_helper"

# The list of days beside the Journal's entries on computers (pages/entries/index.js).
RSpec.describe "The Journal with its days beside it", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:list) { find("aside", visible: :all) }

  before do
    days = Date.new(2026, 3, 1)..Date.new(2026, 3, 12)
    days.each { |day| write(day, "<p>#{"What happened on the #{day.day.ordinalize}. " * 12}</p>") }
    sign_in user
    page.current_window.resize_to(1280, 900)
  end

  after { page.current_window.resize_to(1400, 1400) }

  def write(day, body)
    FactoryBot.create(:entry, user: user, date: day, body: body)
  end

  def press(key)
    page.send_keys(key)
  end

  # The day marked in the list.
  def have_marked(day)
    have_css("aside a[aria-current=true]", text: day, count: 1, normalize_ws: true)
  end

  # How far an entry is from the top bar, not counting the space over its date.
  def offset(day)
    entry = user.entries.find_by!(date: Date.new(2026, 3, day))
    page.evaluate_script(<<~JS) - 64
      (function(entry) { return entry.getBoundingClientRect().top + parseFloat(getComputedStyle(entry).paddingTop); })(document.getElementById("entry-#{entry.id}"))
    JS
  end

  it "keeps an entry well clear of the one before, line in the middle" do
    visit entries_path
    first, second = page.all(".s-journal-row").first(2)
    bottom = first.evaluate_script("this.lastElementChild.getBoundingClientRect().bottom")
    line = second.evaluate_script("this.getBoundingClientRect().top")
    date = second.find("h3").evaluate_script("this.getBoundingClientRect().top")

    expect(line - bottom).to be_within(2).of(56)
    expect(date - line).to be_between(40, 56)
  end

  it "goes to the day that's clicked, then up and down from there" do
    visit entries_path
    expect(page).to have_marked("THU 12")
    # Right beside the pages down the left, and under the top bar.
    expect(page.evaluate_script("(function(box) { return [box.left, box.top]; })(document.querySelector('aside').getBoundingClientRect())")).to eq [184, 64]

    list.all("li a")[4].click
    expect(page).to have_marked("SUN 8")
    expect(offset(8)).to be_within(1).of(0)

    press(:down)
    expect(page).to have_marked("SAT 7")
    expect(offset(7)).to be_within(1).of(0)
    press(:up)
    expect(page).to have_marked("SUN 8")
  end

  it "follows the page as it scrolls, with the up and down keys left to the page" do
    visit entries_path
    page.execute_script("window.scrollBy(0, #{offset(9)})")
    expect(page).to have_marked("MON 9")

    page.execute_script("window.scrollTo(0, 0)")
    expect(page).to have_marked("THU 12")
    press(:down)
    expect(page).to have_marked("THU 12")
  end

  it "marks the last day, which can't reach the top, once it's asked for" do
    visit entries_path
    list.all("li a").last.click
    expect(page).to have_marked("SUN 1")
    expect(offset(1)).to be > 1
  end

  it "goes to the day before with left and the day after with right, whichever is first" do
    visit entries_path
    press(:left)
    expect(page).to have_marked("WED 11")
    press(:right)
    expect(page).to have_marked("THU 12")

    visit group_entries_path("2026", "03")
    expect(page).to have_marked("SUN 1")
    press(:right)
    expect(page).to have_marked("MON 2")
  end

  it "opens On This Day in place" do
    write(Date.new(2024, 3, 12), "<p>Two years before</p>")
    visit entries_path

    link = find("a", text: "On This Day", match: :first)
    link.click
    expect(page).to have_css("article li a[href='/entries/2024/3/12']", text: "Two years before")
    expect(link["aria-expanded"]).to eq "true"
    ids = page.evaluate_script("Array.from(document.querySelectorAll('[id]'), function(element) { return element.id; })")
    expect(ids).to eq ids.uniq

    link.click
    expect(page).to have_no_css("article li a")
  end

  it "opens On This Day to what PRO has, on a Free account" do
    user.update!(plan: "Free")
    write(Date.new(2024, 3, 12), "<p>Two years before</p>")
    visit entries_path

    find("a", text: "On This Day", match: :first).click
    within("article", match: :first) do
      expect(page).to have_link("See PRO plans")
      expect(page).to have_no_text("Two years before")
    end
  end

  it "has the years in a menu, and no list, on a smaller window" do
    page.current_window.resize_to(900, 900)
    visit entries_path
    expect(page).to have_no_css("aside").and have_no_css(".s-side-nav")

    find("summary", text: "All Entries").click
    expect(page).to have_link("2026 12")
    press(:escape)
    expect(page).to have_no_link("2026 12")

    find("summary", text: "All Entries").click
    click_link "March 12"
    expect(page).to have_css("summary", text: "Entries from Mar 2026")
  end
end
