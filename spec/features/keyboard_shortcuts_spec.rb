# frozen_string_literal: true

require "rails_helper"

# "c" for a new entry, and the keys shown with their buttons (shortcuts.js).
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

  it "opens Write with c from Today and the Journal" do
    [today_path, entries_path, entries_calendar_path].each do |path|
      visit path
      press "c"
      expect(page).to have_current_path(new_entry_path)
      expect(find(".note-editable").text).to be_blank # the letter isn't typed there
    end
  end

  it "leaves c alone in a field, in the browser's own shortcuts, while editing and on other pages" do
    visit today_path
    page.execute_script("document.querySelector('main, body').insertAdjacentHTML('afterbegin', '<input id=\"field\">')")
    find_by_id("field").send_keys("c")
    expect(find_by_id("field").value).to eq("c")
    page.execute_script("document.activeElement.blur()")
    ignored = page.evaluate_script(<<~JS)
      ["ctrlKey", "metaKey", "altKey"].every(function(held) {
        return document.body.dispatchEvent(new KeyboardEvent("keydown", { key: "c", [held]: true, bubbles: true, cancelable: true }));
      })
    JS
    expect(ignored).to be(true)
    expect(page).to have_current_path(today_path)

    [edit_entry_path(entry), search_path, edit_user_registration_path].each do |path|
      visit path
      page.execute_script("document.activeElement.blur()")
      press "c"
      expect(page).to have_no_css("html[data-loading]")
      expect(page).to have_current_path(path)
    end
  end

  it "shows a button's keys on hover" do
    visit today_path
    expect(tip(find(".site-header__write"))).to eq("New entry C")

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

  it "shows them on a Free account's Write too" do
    user.update!(plan: "Free")
    visit new_entry_path
    expect(tip(find_button("Save"))).to eq("Save entry Ctrl+Enter")
  end
end
