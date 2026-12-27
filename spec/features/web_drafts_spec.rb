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

  def editor_html
    page.evaluate_script("document.querySelector('.note-editable').innerHTML")
  end

  def start_writing(words)
    visit new_entry_path
    find_by_id("today-entry-body").set(words)
    expect(page).to have_content("Draft saved")
  end

  before { sign_in user }

  it "puts back what wasn't saved, and forgets it once it is" do
    start_writing("A fox on the porch.")
    # The whole phrase: scrambled text holds no spaces, but can spell out a short word by chance.
    expect(stored_drafts.sole).not_to include("fox on the porch")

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

  it "stops saying there's a draft while saving" do
    %w[Free PRO\ Monthly\ PayHere].each do |plan|
      user.update!(plan: plan)
      visit new_entry_path
      find("#today-entry-body, .note-editable").send_keys("A fox on the porch.")
      expect(page).to have_content("Draft saved")

      # Before the server answers.
      page.execute_script("document.addEventListener('submit', function(event) { event.preventDefault(); })")
      click_button "Save"
      expect(page).to have_button("Saving…", disabled: true)
      expect(page).to have_no_content("Draft saved")
      page.execute_script("window.dispatchEvent(new PageTransitionEvent('pageshow', { persisted: true }))")
      expect(page).to have_button("Save", exact: true).and have_content("Draft saved")
    end
  end

  it "keeps yesterday's draft on yesterday" do
    visit new_entry_path
    page.execute_script("document.getElementById('today-entry-date').value = arguments[0]", (today - 1).iso8601)
    body.set("The neighbor's cat.")
    expect(page).to have_content("Draft saved")

    visit new_entry_path
    expect(page).to have_css("h1", text: (today - 1).strftime("%A, %B %-d"))
    click_button "Save"

    expect(page).to have_content("The neighbor's cat.")
    expect(user.entries.sole.date.to_date).to eq(today - 1)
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
      expect(page).to have_field("entry[date]", with: (today - 3).strftime("%B %-d, %Y"), visible: :all)

      click_button "Save"
      expect(page).to have_content("Entry created successfully!")
      expect(user.entries.sole.date.to_date).to eq(today - 3)
      expect(stored_drafts).to be_empty
    end

    it "puts a new entry's draft at the end of its day's entry, once" do
      visit new_entry_path(day: (today - 3).iso8601)
      editor.send_keys("Snow by noon")
      expect(page).to have_content("Draft saved")

      FactoryBot.create(:entry, user: user, body: "<p>From the phone</p>", date: today - 3)
      visit new_entry_path(day: (today - 3).iso8601)
      expect(page).to have_content("Restored your unsaved draft.")
      expect(editor_html).to eq "<p>From the phone</p><hr><p>Snow by noon</p>"
      sleep 1
      expect(stored_drafts.size).to eq 1

      visit new_entry_path(day: (today - 3).iso8601)
      expect(page).to have_content("Restored your unsaved draft.")
      expect(editor_html).to eq "<p>From the phone</p><hr><p>Snow by noon</p>"
    end

    it "drops a new entry's draft that was saved after all" do
      visit new_entry_path(day: (today - 3).iso8601)
      editor.send_keys("Snow by noon")
      expect(page).to have_content("Draft saved")
      FactoryBot.create(:entry, user: user, body: "<p>Snow by noon</p>", date: today - 3)

      visit new_entry_path(day: (today - 3).iso8601)
      sleep 1
      expect(editor_html).to eq "<p>Snow by noon</p>"
      expect(page).to have_no_content("Restored your unsaved draft.")
      expect(stored_drafts).to be_empty
    end

    it "keeps an entry's draft and what's typed before it's back, with the cursor at the end" do
      FactoryBot.create(:entry, user: user, body: "<p>First words</p>", date: today - 3)
      visit new_entry_path(day: (today - 3).iso8601)
      editor.send_keys(" and more")
      expect(page).to have_content("Draft saved")

      # As write_in_place.js does with what was typed while Write loaded.
      early = page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
        document.addEventListener("DOMContentLoaded", function() { jQuery(function() { document.execCommand("insertText", false, " Early"); }); });
      JS
      visit new_entry_path(day: (today - 3).iso8601)
      expect(page).to have_content("Restored your unsaved draft.")
      page.active_element.send_keys(" and late")
      expect(editor.text.squish).to match(/\AFirst words and more.*Early and late\z/)
    ensure
      page.driver.browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: early["identifier"]) if early
    end

    it "goes to a waiting draft's day from Write, also when today is written" do
      FactoryBot.create(:entry, user: user, body: "<p>Today</p>", date: today)
      FactoryBot.create(:entry, user: user, body: "<p>Yesterday</p>", date: today - 1)
      visit new_entry_path(day: (today - 3).iso8601)
      editor.send_keys("Half a thought")
      expect(page).to have_content("Draft saved")

      visit new_entry_path
      expect(page).to have_content("Restored your unsaved draft.")
      expect(editor_html).to eq "<p>Half a thought</p>"
      expect(page).to have_field("entry[date]", with: (today - 3).strftime("%B %-d, %Y"), visible: :all)
    end

    it "keeps the day picked after writing" do
      visit new_entry_path
      editor.send_keys("Words first")
      page.execute_script("$('.pickadate').pickadate('picker').set('select', arguments[0], { format: 'yyyy-mm-dd' })", (today - 4).iso8601)
      sleep 1 # past the wait before a save
      visit new_entry_path
      expect(page).to have_content("Restored your unsaved draft.")
      expect(page).to have_field("entry[date]", with: (today - 4).strftime("%B %-d, %Y"), visible: :all)
    end

    it "keeps the draft when a save fails" do
      entry = FactoryBot.create(:entry, user: user, body: "<p>First words</p>", date: today - 1)
      [new_entry_path, edit_entry_path(entry)].each do |path|
        visit path
        editor.send_keys([:control, :end], " still here")
        page.execute_script("document.querySelector('.pickadate').value = 'January 1, 1850'")
        click_button "Save"
        expect(page).to have_css("#error_explanation")
        expect(page).to have_content("Draft saved in this browser")
        sleep 1
        expect(stored_drafts.size).to eq 1

        visit path
        expect(page).to have_content("Restored your unsaved draft.")
        expect(editor).to have_content("still here")
        accept_confirm { click_button "Start over" }
        expect(page).to have_no_content("Restored your unsaved draft.")
      end
    end

    it "carries a draft across a change of plan, either way" do
      user.update!(plan: "Free")
      visit new_entry_path
      body.set("One <b>line</b>\nand another\n\nNew paragraph")
      expect(page).to have_content("Draft saved")

      user.update!(plan: "PRO Monthly PayHere")
      visit new_entry_path
      expect(page).to have_content("Restored your unsaved draft.")
      expect(editor_html).to eq "<p>One &lt;b&gt;line&lt;/b&gt;<br>and another</p><p>New paragraph</p>"
      expect(page).to have_field("entry[date]", with: today.strftime("%B %-d, %Y"), visible: :all)
      expect(page).to have_content("Draft saved")

      user.update!(plan: "Free")
      visit new_entry_path
      expect(page).to have_content("Restored your unsaved draft.")
      expect(body.value).to eq "One <b>line</b>\nand another\n\nNew paragraph"
    end

    it "keeps an edit, and what the entry has gained since" do
      entry = FactoryBot.create(:entry, user: user, body: "<p>First words</p>", date: today - 1)
      visit edit_entry_path(entry)
      editor.send_keys([:control, :end], " and more")
      expect(page).to have_content("Draft saved")

      visit edit_entry_path(entry)
      expect(page).to have_content("Restored your unsaved draft.")
      expect(editor).to have_content("First words and more")

      entry.update!(body: "<p>Changed on the phone</p>")
      visit edit_entry_path(entry)
      expect(page).to have_content("This entry has changed since, so your draft is below the line.")
      expect(editor_html).to eq "<p>Changed on the phone</p><hr><p>First words and more</p>"
      expect(page).to have_content("Draft saved")

      visit edit_entry_path(entry)
      expect(page).to have_content("Restored your unsaved draft.")
      expect(page).to have_no_content("This entry has changed since")
      expect(editor_html).to eq "<p>Changed on the phone</p><hr><p>First words and more</p>"
    end

    it "leaves an edited entry on the day it was moved to elsewhere" do
      entry = FactoryBot.create(:entry, user: user, body: "<p>First words</p>", date: today - 1)
      visit edit_entry_path(entry)
      editor.send_keys([:control, :end], " and more")
      expect(page).to have_content("Draft saved")

      entry.update!(date: today - 5)
      visit edit_entry_path(entry)
      expect(editor).to have_content("First words and more")
      expect(page).to have_field("entry[date]", with: (today - 5).strftime("%B %-d, %Y"), visible: :all)
    end

    it "doesn't put back an edit the entry already has" do
      entry = FactoryBot.create(:entry, user: user, body: "<p>First words</p>", date: today - 1)
      visit edit_entry_path(entry)
      editor.send_keys([:control, :end], " and more")
      expect(page).to have_content("Draft saved")

      entry.update!(body: "<p>First words and more</p>")
      visit edit_entry_path(entry)
      expect(page).to have_no_content("Restored your unsaved draft.", wait: 2)
      expect(editor_html).to eq "<p>First words and more</p>"
    end

    it "keeps the lines and links of a formatted draft on a Free account" do
      visit new_entry_path
      page.execute_script("$('#entry_entry').summernote('code', arguments[0])",
                          "<h2>Trip</h2><p>Read <a href='https://example.com/a'>this</a></p>Bring<ul><li>boots</li><li>tea</li></ul>")
      expect(page).to have_content("Draft saved")

      user.update!(plan: "Free")
      visit new_entry_path
      expect(page).to have_content("Restored your unsaved draft.")
      expect(body.value).to eq "Trip\n\nRead this (https://example.com/a)\n\nBring\n\nboots\ntea"
    end
  end
end
