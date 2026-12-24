# frozen_string_literal: true

require "rails_helper"

# Bootstrap's JavaScript was replaced by app/assets/javascripts/ui.js and
# Summernote's lite build. These cover the pieces people click on, and the
# navigation at both sizes.
RSpec.describe "Navigation, tooltips and the entry editor", type: :feature, js: true do
  include_context "has all objects"

  before { sign_in paid_user }

  def on_phone
    page.current_window.resize_to(390, 844)
    yield
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  def visible_tabs
    all(".site-nav a").map { |link| link.text.strip }
  end

  it "lists the five places across the top on computers, with Write as a button" do
    visit entries_path

    expect(visible_tabs).to eq(%w[Today Journal Search Settings Write])
    expect(page.evaluate_script("document.querySelector('.site-nav').getBoundingClientRect().bottom")).to be < 100
  end

  it "puts them in tabs along the bottom on phones, with Write in the middle" do
    on_phone do
      visit entries_path

      expect(visible_tabs).to eq(%w[Today Journal Write Search Settings])
      gap = page.evaluate_script("window.innerHeight - document.querySelector('.site-nav').getBoundingClientRect().bottom")
      expect(gap).to eq(0)
    end
  end

  it "reaches the pages under Settings, and logs out, from the tabs on a phone" do
    on_phone do
      visit today_path
      within(".site-nav") { click_link "Settings" }
      click_link "Security"
      expect(page).to have_current_path(security_path)

      click_link "Log out"
      expect(page).to have_no_css(".site-nav")
    end
  end

  it "keeps Save Settings above the tabs on a phone" do
    on_phone do
      visit edit_user_registration_path

      covered = page.evaluate_script(<<~JS)
        document.querySelector("[type=submit][value='Save Settings']").getBoundingClientRect().bottom >
          document.querySelector(".site-nav").getBoundingClientRect().top
      JS
      expect(covered).to be(false)
    end
  end

  it "shows an element's title as a tooltip on hover" do
    visit entries_path
    tip_target = first("[rel='tooltip']")
    title = tip_target["data-original-title"]
    expect(title).to be_present

    tip_target.hover

    expect(page).to have_css(".tooltip.in .tooltip-inner", text: title)
    # Screen readers announce it through aria-describedby while it shows.
    tooltip_id = find(".tooltip.in")["id"]
    expect(tooltip_id).to be_present
    expect(tip_target["aria-describedby"]).to eq(tooltip_id)

    find(".site-header__wordmark").hover
    expect(page).to have_no_css(".tooltip")
    expect(tip_target["aria-describedby"]).to be_nil
  end

  it "inserts a link from the editor's link dialog" do
    visit new_entry_path
    # Type and select with the keyboard: Summernote only records a selection
    # from key and mouse events, not one set from script.
    editor = find(".note-editable")
    editor.click
    editor.send_keys("see example", [:shift, :home])

    find(".note-toolbar button[aria-label^='Link']").click
    within(".note-modal.link-dialog") do
      expect(find(".note-link-text").value).to eq("see example")
      find(".note-link-url").set("example.com")
      find(".note-link-btn").click
    end

    expect(page).to have_css(".note-editable a[href='http://example.com']", text: "see example")
    expect(page).to have_no_css(".note-modal.link-dialog.open")
  end
end
