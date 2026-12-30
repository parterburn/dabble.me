# frozen_string_literal: true

require "rails_helper"

# The Journal (entries/index): dated rows, "Show more" on phones, and each entry's menu.
RSpec.describe "The Journal", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:long) { "<p>First words.</p>#{'<p>A line in the middle.</p>' * 12}<p>Last words, with <a href=\"https://example.com\">a link</a>.</p>" }
  let!(:entry) { FactoryBot.create(:entry, user: user, date: Date.new(2026, 3, 9), body: long) }
  let(:words) { find("#entry-#{entry.id} .s-journal-text") }

  before { sign_in user }

  def cut?
    page.evaluate_script("(function(text) { return text.scrollHeight > text.clientHeight; })(document.querySelector('.s-journal-text'))")
  end

  # Phones, tablets, and computers without room for the list of days.
  [390, 820, 1000].each do |width|
    it "keeps the day in view while a long entry scrolls by, #{width}px wide" do
      page.current_window.resize_to(width, 844)
      entry.update!(body: "<p>A line.</p>" * 100)
      visit entries_path
      click_button "Show more" if width < 768
      expect(page).to have_no_button("Show more")
      page.execute_script("window.scrollTo(0, 1200)")
      month = find("h2", text: "March 2026").evaluate_script("this.closest('.s-journal-month').getBoundingClientRect().bottom")
      day = find("#entry-#{entry.id} h3").evaluate_script("this.getBoundingClientRect().top")
      expect(page.evaluate_script("window.scrollY")).to eq(1200)
      expect(day).to be_within(1).of(month + 8)
    ensure
      page.current_window.resize_to(1400, 1400)
    end
  end

  describe "on a phone" do
    before { page.current_window.resize_to(390, 844) }
    after { page.current_window.resize_to(1400, 1400) }

    it "shows a long entry's first lines, and the rest on Show more" do
      visit entries_path
      expect(page).to have_button("Show more")
      expect(cut?).to be(true)
      height = page.evaluate_script("document.querySelector('.s-journal-text').clientHeight")
      expect(height).to be_between(130, 185) # seven lines at most, and no half lines

      click_button "Show more"
      expect(page).to have_no_button("Show more")
      expect(cut?).to be(false)
      # The button is gone, so the keyboard carries on from the words.
      expect(page.evaluate_script("document.activeElement.className")).to include("s-journal-text")
    end

    it "shows the rest on a tap on the words" do
      visit entries_path
      expect(page).to have_button("Show more")
      words.click(x: 40, y: 20)
      expect(page).to have_no_button("Show more")
      expect(cut?).to be(false)
    end

    it "opens an entry on a tap, once all of it shows" do
      visit entries_path
      expect(page).to have_button("Show more")
      words.click(x: 40, y: 20)
      expect(page).to have_no_button("Show more")
      expect(page).to have_no_css("[data-loading]") # as it would on its way to another page
      expect(page).to have_current_path(entries_path)
      words.click(x: 40, y: 20)
      expect(page).to have_current_path("/entries/2026/3/9")
    end

    it "has no menu here, as the entry's page has it" do
      entry.update!(body: "<p>Few words.</p>")
      visit entries_path
      expect(page).to have_css("#entry-#{entry.id}").and have_no_button("Actions for March 9, 2026")
      visit search_path(search: { term: "words" })
      expect(page).to have_css("#entry-#{entry.id}").and have_no_button("Actions for March 9, 2026")
      find("#entry-#{entry.id}").click(x: 5, y: 5)
      expect(page).to have_current_path("/entries/2026/3/9")
      expect(page).to have_button("Actions for March 9, 2026")
    end

    it "opens its page from the photo too, not the photo by itself, also when that's all there is" do
      entry.update_columns(image: "photo.jpg", body: nil)
      visit entries_path
      find(".j-photo").click
      expect(page).to have_current_path("/entries/2026/3/9")
      expect(page.windows.size).to eq 1
    end

    it "leaves a tap on a link alone" do
      entry.update!(body: "<p>A short day, with <a href=\"#here\">a link</a>.</p>")
      visit entries_path
      click_link "a link"
      expect(page).to have_no_css("[data-loading]")
      expect(page).to have_current_path(entries_path)
    end

    it "opens the rest of a long entry on Songs from Read more, and its page from the rest" do
      entry.update_columns(songs: [{ spotify_id: "abc", title: "Song", artists: ["Someone"] }])
      visit spotify_path
      find("summary", text: "Read more").click
      expect(page).to have_no_css("summary", text: "Read more")
      expect(page).to have_css(".s-journal-text", count: 1)
      expect(page).to have_no_css("[data-loading]")
      find(".s-journal-text").click(x: 5, y: 5)
      expect(page).to have_current_path("/entries/2026/3/9")
    end

    it "shows the rest when the keyboard reaches a link in it" do
      visit entries_path
      expect(page).to have_button("Show more")
      page.execute_script("document.querySelector('.s-journal-text a').focus()")
      expect(page).to have_no_button("Show more")
      expect(cut?).to be(false)
    end

    it "shows a short entry whole" do
      entry.update!(body: "<p>A short day.</p>")
      visit entries_path
      expect(page).to have_content("A short day.")
      expect(page).to have_no_button("Show more")
      expect(cut?).to be(false)
    end
  end

  it "shows every entry in full on a computer" do
    visit entries_path
    expect(page).to have_content("Last words")
    expect(page).to have_no_button("Show more")
    expect(cut?).to be(false)
    words.click
    expect(page).to have_no_css("[data-loading]")
    expect(page).to have_current_path(entries_path)
  end

  describe "an entry's menu" do
    let(:dots) { find("button[aria-label='Actions for March 9, 2026']") }

    before { visit entries_path }
    after { page.current_window.resize_to(1400, 1400) }

    it "always shows its dots" do
      find("h2", text: "March 2026").hover
      expect(page).to have_button("Actions for March 9, 2026")
      page.current_window.resize_to(390, 844)
      expect(page).to have_no_button("Actions for March 9, 2026")
    end

    it "opens on a click, and closes on Escape or a click elsewhere" do
      dots.click
      expect(page).to have_link("Edit Entry", href: edit_entry_path(entry))
      dots.send_keys(:escape)
      expect(page).to have_no_link("Edit Entry")
      expect(page.evaluate_script("document.activeElement.getAttribute('aria-label')")).to eq("Actions for March 9, 2026")

      dots.click
      expect(page).to have_link("Edit Entry")
      words.click(x: 5, y: 5)
      expect(page).to have_no_link("Edit Entry")
    end

    it "opens under a mouse, and closes once it leaves" do
      dots.hover
      expect(page).to have_link("Edit Entry")
      find("h2", text: "March 2026").hover
      expect(page).to have_no_link("Edit Entry")
    end

    it "stays closed under the mouse that closed it" do
      dots.click
      dots.click
      page.driver.browser.action.move_by(3, 3).perform
      expect(page).to have_no_link("Edit Entry")
    end

    it "asks before deleting, naming the day" do
      dots.click
      dismiss_confirm("Delete your entry from March 9, 2026? There is no undo.") { click_link "Delete Entry" }
      expect(user.entries.count).to eq 1

      dots.click
      accept_confirm { click_link "Delete Entry" }
      expect(page).to have_no_content("First words.")
      expect(user.entries.count).to eq 0
    end
  end
end
