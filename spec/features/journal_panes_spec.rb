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

  describe "On This Day under the entry that's gone to" do
    before do
      [12, 11, 9].each { |day| write(Date.new(2024, 3, day), "<p>Two years before the #{day.ordinalize}</p>") }
      visit entries_path
    end

    # What the page has asked for since it opened.
    def asked
      page.evaluate_script("performance.getEntriesByType('resource').filter(function(file) { return file.initiatorType === 'xmlhttprequest'; }).map(function(file) { return file.name; })")
          .map { |url| URI(url).path }
    end

    it "opens for a click in the list, and the one before it closes" do
      list.find("a", text: "11").click
      expect(page).to have_css("article li a", text: "Two years before the 11th", count: 1)
      expect(offset(11)).to be_within(1).of(0)
      list.find("a", text: "11").click # again, which leaves it

      list.find("a", text: "9", match: :first).click
      expect(page).to have_css("article li a", text: "Two years before the 9th")
      expect(page).to have_css("article li a", count: 1)
      expect(offset(9)).to be_within(1).of(0)

      # No other year to show for this one.
      list.find("a", text: "10").click
      expect(page).to have_no_css("article li a")
      expect(offset(10)).to be_within(1).of(0)
    end

    it "opens for the arrow keys too" do
      list.find("a", text: "12").click
      expect(page).to have_css("article li a", text: "Two years before the 12th")
      3.times { press(:down) }
      expect(page).to have_css("article li a", text: "Two years before the 9th")
      expect(page).to have_css("article li a", count: 1)
    end

    it "opens at once, as all of them come in one go before any is opened" do
      expect(page).to have_css("article li a", text: "Two years before", count: 3, visible: :all)
      opened = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll(".s-journal-days a[href^='#entry-']")).slice(0, 2).map(function(day) {
          day.click();
          return Array.from(document.querySelectorAll("article li a")).filter(function(row) { return row.checkVisibility(); }).map(function(row) { return row.pathname; });
        })
      JS
      expect(opened).to eq [["/entries/2024/3/12"], ["/entries/2024/3/11"]]
      expect(asked).to eq ["/entries/on_this_day"]
    end

    it "stays closed while the page scrolls by" do
      page.execute_script("window.scrollBy(0, #{offset(9)})")
      expect(page).to have_marked("MON 9")
      sleep 0.5
      expect(page).to have_no_css(".j-on-this-day [aria-expanded=true]")
    end

    it "closes again when it can't be had" do
      allow_any_instance_of(EntriesController).to receive(:on_this_day) { |controller| controller.head(:service_unavailable) }
      visit entries_path
      list.find("a", text: "11").click
      sleep 0.5
      expect(page).to have_no_css(".j-on-this-day [aria-expanded=true]")
      expect(page).to have_current_path(entries_path)
    end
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

  describe "on a smaller window" do
    before { page.current_window.resize_to(900, 900) }

    let(:month) { find_button("March 2026, filter by year or month") }

    it "has the years under a month's name, and no list" do
      visit entries_path
      expect(page).to have_no_css("aside").and have_no_css(".s-side-nav")
      expect(page).to have_no_link("show all entries")

      month.click
      expect(page).to have_link("2026 12")
      press(:escape)
      expect(page).to have_no_link("2026 12")
      expect(page.evaluate_script("document.activeElement.getAttribute('aria-expanded')")).to eq "false"

      month.click
      month.click
      expect(page).to have_no_link("2026 12")

      month.click
      click_link "March 12"
      expect(page).to have_current_path(group_entries_path("2026", "03"))
      click_link "Mar 2026, show all entries"
      expect(page).to have_current_path(entries_path)
    end

    it "stays open for a press on its own edge, as on its scrollbar" do
      visit entries_path
      month.click
      menu = find_by_id("month-menu")
      menu.click(x: 3 - (menu.rect.width / 2).to_i, y: 0) # from its middle
      expect(page).to have_link("2026 12")
      expect(page.evaluate_script("document.activeElement.id")).to eq "month-menu"
    end

    it "opens where no year or month is marked" do
      visit "/entries/2026/3"
      month.click
      expect(page).to have_link("March 12")
      expect(page.driver.browser.logs.get(:browser).map(&:message).grep(/TypeError/)).to be_empty
    end

    it "opens it from a month further down, over the name when there's more room there" do
      (1..12).each { |day| write(Date.new(2026, 2, day), "<p>February</p>") }
      visit group_entries_path("2026")
      expect(page).to have_link("2026, show all entries")
      page.execute_script(<<~JS)
        var band = document.querySelectorAll("#entries section")[1].firstElementChild;
        window.scrollBy(0, band.getBoundingClientRect().bottom - window.innerHeight + 20);
      JS
      find_button("February 2026, filter by year or month").click
      inside = page.evaluate_script(<<~JS)
        (function(menu, band) { return menu.bottom <= band.top && menu.top >= 64; })(
          document.getElementById("month-menu").getBoundingClientRect(),
          document.querySelectorAll("#entries section")[1].firstElementChild.getBoundingClientRect())
      JS
      expect(inside).to be true
    end

    it "closes on a tap on an entry on a phone, without opening it" do
      page.current_window.resize_to(500, 900)
      visit entries_path
      month.click
      expect(page).to have_link("2026 12")
      page.execute_script("document.getElementById('month-menu').style.maxHeight = '60px'")
      page.all(".s-journal-text")[2].click
      expect(page).to have_no_link("2026 12")
      expect(page).to have_no_css("[data-opening]")
      expect(page).to have_current_path(entries_path)
    end
  end

  it "has no menu on the months where the years are down the side" do
    visit group_entries_path("2026")
    expect(page).to have_css(".s-side-nav")
    expect(page).to have_no_button("March 2026, filter by year or month")
    expect(page).to have_no_link("2026, show all entries")
  end
end
