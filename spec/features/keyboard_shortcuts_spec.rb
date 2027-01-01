# frozen_string_literal: true

require "rails_helper"

# The keys that open pages, the list of them all, and those shown with their buttons (shortcuts.js).
RSpec.describe "Keyboard shortcuts", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let!(:entry) { FactoryBot.create(:entry, user: user, date: 3.days.ago.to_date, body: "<p>Pancakes</p>") }

  before { sign_in user }

  def press(*keys)
    page.active_element.send_keys(*keys)
  end

  def tip(button)
    button.hover
    find(".tooltip.in .tooltip-inner").text
  end

  def leave_the_field
    page.execute_script("document.activeElement.blur()")
  end

  it "opens Write, Search, the tabs and the pages under Journal" do
    FactoryBot.create(:entry, user: user, date: Date.new(entry.date.year - 1, 6, 1)) # two years, so Stats has all of them
    { ["n"] => new_entry_path, ["/"] => search_path, %w[g t] => today_path, %w[g j] => entries_path, %w[g e] => edit_user_registration_path,
      %w[g c] => entries_calendar_path, %w[g p] => group_entries_path("photos"), %w[g o] => spotify_path, %w[g s] => rewind_path("all") }.each do |keys, path|
      visit entry_path(entry)
      keys.each { |key| press key }
      expect(page).to have_current_path(path)
      expect(find(".note-editable").text).to be_blank if path == new_entry_path # the letter isn't typed there
      expect(find_field("Search your entries").value).to be_blank if path == search_path
    end
  end

  it "goes to the search box when Search is already open" do
    visit search_path(search: { term: "Pancakes" })
    leave_the_field
    press "/"
    expect(page.active_element.value).to eq("Pancakes")
    expect(page).to have_current_path(search_path, ignore_query: true)
  end

  it "leaves the search box with Esc once it's empty" do
    visit search_path
    field = find_field("Search your entries")
    field.send_keys("Pan", :escape)
    expect(field.value).to be_blank
    expect(page.active_element).to eq(field)
    press :escape
    expect(page.active_element.tag_name).to eq("body")
    %w[g t].each { |key| press key }
    expect(page).to have_current_path(today_path)
  end

  it "leaves the keys alone in a field, in the browser's own shortcuts and while editing" do
    visit today_path
    page.execute_script("document.querySelector('main, body').insertAdjacentHTML('afterbegin', '<input id=\"field\">')")
    find_by_id("field").send_keys("n/gt?")
    expect(find_by_id("field").value).to eq("n/gt?")
    leave_the_field
    ignored = page.evaluate_script(<<~JS)
      ["ctrlKey", "metaKey", "altKey"].every(function(held) {
        return document.body.dispatchEvent(new KeyboardEvent("keydown", { key: "n", [held]: true, bubbles: true, cancelable: true }));
      })
    JS
    expect(ignored).to be(true)
    %w[t j s x].each { |key| press key } # nothing without g
    %w[g x t].each { |key| press key }
    expect(page).to have_no_css("html[data-loading]")
    expect(page).to have_current_path(today_path)

    visit edit_entry_path(entry)
    leave_the_field
    %w[n / g t].each { |key| press key }
    expect(page).to have_no_css("html[data-loading]")
    expect(page).to have_current_path(edit_entry_path(entry))
  end

  it "lists them all with ?" do
    visit today_path
    press "?"
    within("dialog[open]") do
      expect(page).to have_css("div", text: /\ANew entry\s+N\z/)
      expect(page).to have_css("div", text: /\AJournal\s+G then J\z/)
      expect(page).to have_css("div", text: /\AStats\s+G then S\z/)
      expect(page).to have_css("div", text: /\ASettings\s+G then E\z/)
      expect(page).to have_css("div", text: /\ABold\s+Ctrl\+B\z/)
      expect(page).to have_css("div", text: /\AAdd matching tags\s+Ctrl\+Alt\+3\z/)
    end
    press "n"
    expect(page).to have_css("dialog[open]")
    press :escape
    expect(page).to have_no_css("dialog[open]")
    expect(page).to have_current_path(today_path)

    press "?"
    click_button "Close"
    expect(page).to have_no_css("dialog[open]")
  end

  it "lists them while writing, and goes back to the words" do
    visit new_entry_path
    find(".note-editable").send_keys("One?")
    expect(page).to have_no_css("dialog[open]")
    press [:control, "/"]
    expect(page).to have_css("dialog[open]", text: "Keyboard shortcuts")
    page.execute_script(<<~JS) # not saved from behind the list
      document.body.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", ctrlKey: true, bubbles: true, cancelable: true }))
    JS
    press :escape
    expect(page).to have_no_css("dialog[open]")
    expect(page).to have_current_path(new_entry_path)
    press " Two"
    expect(find(".note-editable").text).to eq("One? Two")
  end

  it "leaves PRO's shortcuts off a Free account's list" do
    user.update!(plan: "Free")
    visit today_path
    press "?"
    within("dialog[open]") do
      expect(page).to have_text("Save")
      expect(page).to have_no_text("Bold")
      expect(page).to have_no_text("tag")
    end
  end

  it "shows a button's keys on hover" do
    visit new_entry_path
    expect(tip(find_button("Bold"))).to eq("Bold Ctrl+B")
    expect(find_button("Bold")["aria-keyshortcuts"]).to eq("Control+B")
    expect(tip(find_button("Italic"))).to eq("Italic Ctrl+I")
    expect(tip(find_button("Underline"))).to eq("Underline Ctrl+U")
    expect(tip(find_button("Link"))).to eq("Link Ctrl+K")
    expect(tip(find_button("Tags"))).to eq("Tags")
    expect(tip(find_button("Save"))).to eq("Save entry Ctrl+Enter")
    expect(page.evaluate_script("document.querySelector('.tooltip').getBoundingClientRect().right <= innerWidth")).to be(true)
  end

  it "shows nothing on the Write button" do
    visit today_path
    find(".site-header__write").hover
    expect(find(".site-header__write")[:title]).to be_blank
    expect(page).to have_no_css(".tooltip")
  end

  it "shows them on a Free account's Write too" do
    user.update!(plan: "Free")
    visit new_entry_path
    expect(tip(find_button("Save"))).to eq("Save entry Ctrl+Enter")
  end
end
