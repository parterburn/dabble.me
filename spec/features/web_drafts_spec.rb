# frozen_string_literal: true

require "rails_helper"

# Unsaved writing kept in the browser (drafts.js), in a browser.
RSpec.describe "Drafts on the web", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "Free") }
  let(:today) { Time.current.in_time_zone(user.send_timezone).to_date }
  let(:body) { find_by_id("today-entry-body") }

  def stored_drafts
    page.evaluate_script("Object.keys(localStorage).filter(function(name) { return name.startsWith('draft:'); }).map(function(name) { return localStorage.getItem(name); })")
  end

  def start_writing(words)
    visit new_entry_path
    find_by_id("today-entry-body").set(words)
    expect(page).to have_content("Draft saved")
  end

  before { sign_in user }

  it "puts back what wasn't saved, and forgets it once it is" do
    start_writing("A fox on the porch.")
    expect(stored_drafts.sole).not_to include("fox")

    visit new_entry_path
    expect(page).to have_content("Restored your unsaved draft.")
    expect(body.value).to eq "A fox on the porch."

    click_button "Save"
    expect(page).to have_content("entry is saved")
    expect(stored_drafts).to be_empty

    visit new_entry_path
    expect(page).to have_field("body", with: "", wait: 2)
    expect(page).to have_no_content("Restored your unsaved draft.")
  end

  it "keeps the draft when signing in ran out before Save, and only its writer gets it back" do
    start_writing("Half a thought.")
    sign_out user
    click_button "Save"
    expect(page).to have_no_css("#today-entry")
    expect(user.entries).to be_empty

    sign_in FactoryBot.create(:user, plan: "Free")
    visit new_entry_path
    expect(page).to have_no_content("Restored your unsaved draft.", wait: 2)

    sign_out :user
    sign_in user
    visit new_entry_path
    expect(page).to have_content("Restored your unsaved draft.")
    expect(body.value).to eq "Half a thought."
  end

  it "deletes the draft on Start over, and when logging out" do
    start_writing("Never mind.")
    visit new_entry_path
    accept_confirm { click_button "Start over" }
    expect(page).to have_no_content("Restored your unsaved draft.")
    expect(body.value).to eq ""
    expect(stored_drafts).to be_empty

    start_writing("Something private.")
    visit edit_user_registration_path
    click_link "Log out"
    expect(page).to have_no_link("Log out")
    expect(stored_drafts).to be_empty
  end

  it "puts back the prompt, and keeps yesterday's draft on yesterday" do
    Inspiration.create!(category: "Question", body: "What surprised you today?")
    visit new_entry_path
    click_button "Writing prompt"
    page.execute_script(<<~JS, (today - 1).iso8601)
      document.getElementById("today-entry-date").value = arguments[0];
      document.getElementById("today-entry-day").textContent = "Yesterday, as it said";
    JS
    body.set("The neighbor's cat.")
    expect(page).to have_content("Draft saved")

    visit new_entry_path
    expect(page).to have_css("h1", text: "Yesterday, as it said")
    expect(page).to have_content("What surprised you today?")
    click_button "Save"

    expect(page).to have_content("The neighbor's cat.")
    entry = user.entries.sole
    expect(entry.date.to_date).to eq(today - 1)
    expect(entry.inspiration.body).to eq "What surprised you today?"
  end

  context "with PRO" do
    let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
    let(:editor) { find(".note-editable") }

    it "keeps a new entry's formatting and day" do
      visit new_entry_path(day: (today - 3).iso8601)
      editor.send_keys([:control, "b"], "Bold", [:control, "b"], " words")
      expect(page).to have_content("Draft saved")

      visit new_entry_path(day: (today - 5).iso8601)
      expect(page).to have_no_content("Restored your unsaved draft.", wait: 2)

      visit new_entry_path
      expect(page).to have_content("Restored your unsaved draft.")
      expect(editor).to have_css("b, strong", text: "Bold")
      expect(page).to have_field("entry[date]", with: (today - 3).strftime("%B %-d, %Y"))

      click_button "Create Entry"
      expect(page).to have_content("Entry created successfully!")
      expect(user.entries.sole.date.to_date).to eq(today - 3)
      expect(stored_drafts).to be_empty
    end

    it "keeps an edit, unless the entry has changed since" do
      entry = FactoryBot.create(:entry, user: user, body: "<p>First words</p>", date: today - 1)
      visit edit_entry_path(entry)
      editor.send_keys([:control, :end], " and more")
      expect(page).to have_content("Draft saved")

      visit edit_entry_path(entry)
      expect(page).to have_content("Restored your unsaved draft.")
      expect(editor).to have_content("First words and more")

      entry.update!(body: "<p>Changed on the phone</p>")
      visit edit_entry_path(entry)
      expect(page).to have_no_content("Restored your unsaved draft.", wait: 2)
      expect(editor).to have_content("Changed on the phone")
    end
  end
end
