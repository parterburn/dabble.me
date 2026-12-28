# frozen_string_literal: true

require "rails_helper"

# The writing prompt on PRO's Write page, behind the light bulb: a tap puts it in the entry.
RSpec.describe "The writing prompt with PRO", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:editor) { find(".note-editable") }
  let(:question) { "What's surprised you & yours?" }

  def editor_html
    page.evaluate_script("document.querySelector('.note-editable').innerHTML")
  end

  before do
    Inspiration.create!(category: "Question", body: question)
    sign_in user
    visit new_entry_path
    expect(page).to have_no_button(question)
  end

  def add_prompt
    click_button "Writing prompt"
    click_button question
  end

  it "waits behind the light bulb after Today showed it, too" do
    visit new_entry_path(prompt: Inspiration.last.id)
    expect(page).to have_button("Writing prompt")
    expect(page).to have_no_button(question)
  end

  describe "tapped on Today" do
    let(:today) { Time.current.in_time_zone(user.send_timezone).to_date }
    let(:question) { %(What's "new" & yours?) }

    def tap_prompt
      visit today_path
      click_link question
      expect(editor).to have_content(question)
    end

    before { FactoryBot.create(:entry, user: user, date: 1.week.ago) }

    it "is in today's entry, with the cursor under it" do
      tap_prompt
      expect(page).to have_no_button("Writing prompt") # there's no other
      page.active_element.send_keys("The fox.")
      expect(editor_html).to eq %(<p><b>What's "new" &amp; yours?</b></p><p>The fox.</p>)

      click_button "Save"
      expect(page).to have_content("Entry created successfully!")
      expect(user.existing_entry(today.to_s).text_body).to include("The fox.")
    end

    it "is nothing to lose until there's an answer" do
      tap_prompt
      click_link "Cancel"
      expect(page).to have_content("Today's prompt")

      visit new_entry_path
      expect(page).to have_button("Writing prompt")
      expect(page).to have_no_content("Restored your unsaved draft.")
      expect(editor).to have_no_content(question)
    end

    it "goes at the end of today's draft, once" do
      visit new_entry_path(day: today.iso8601)
      editor.send_keys("Pancakes")
      expect(page).to have_content("Draft saved")

      tap_prompt
      page.active_element.send_keys("The fox.")
      expect(editor).to have_content("Pancakes\n#{question}\nThe fox.", normalize_ws: false, exact: true)
      expect(page).to have_content("Draft saved")

      tap_prompt
      expect(page).to have_content("Restored your unsaved draft.")
      expect(editor).to have_content("Pancakes\n#{question}\nThe fox.", normalize_ws: false, exact: true)
    end

    it "goes at the end of an entry that came in since Today was opened" do
      visit today_path
      FactoryBot.create(:entry, user: user, date: today, body: "<p>Pancakes</p>")
      click_link question
      expect(editor).to have_content(question)
      page.active_element.send_keys("The fox.")
      expect(editor).to have_content("Pancakes\n#{question}\nThe fox.", normalize_ws: false, exact: true)
      click_button "Save"
      expect(page).to have_content("Entry successfully updated!")
      expect(user.entries.where(date: today.all_day).sole.body).to include("Pancakes", "The fox.")
    end
  end

  it "goes in in bold, with the cursor under it, and isn't saved apart from the words" do
    add_prompt
    expect(page).to have_no_button(question)
    page.active_element.send_keys("The fox.")
    expect(editor_html).to eq "<p><b>What's surprised you &amp; yours?</b></p><p>The fox.</p>"

    click_button "Save"
    expect(page).to have_content("Entry created successfully!")
    entry = user.entries.sole
    expect(entry.body).to include(ERB::Util.html_escape_once("surprised you & yours?"), "The fox.")
    expect(entry.inspiration_id).to be_nil
  end

  it "goes under the line the writer is on" do
    editor.send_keys("One", :enter, "Two", :up)
    add_prompt
    page.active_element.send_keys("Answer")
    expect(editor_html).to eq "<p>One</p><p><b>What's surprised you &amp; yours?</b></p><p>Answer</p><p>Two</p>"
  end

  it "keeps a formatted first line in one piece" do
    editor.send_keys("I had a ", [:control, "b"], "great", [:control, "b"], " day", *([:left] * 14))
    add_prompt
    page.active_element.send_keys("Answer")
    expect(editor).to have_content("I had a great day\n#{question}\nAnswer", normalize_ws: false, exact: true)
  end

  # A template, or a restored draft, that the writer hasn't been in yet.
  it "goes at the end of text put in for the writer, and is all that undo takes away" do
    page.execute_script("$('#entry_entry').summernote('code', '<p>Good:</p><p>Bad:</p>')")
    add_prompt
    expect(editor_html).to eq "<p>Good:</p><p>Bad:</p><p><b>What's surprised you &amp; yours?</b></p><p><br></p>"
    page.active_element.send_keys([:control, "z"])
    expect(editor_html).to eq "<p>Good:</p><p>Bad:</p>"
  end

  it "goes at the end once the writer has left the text for another field" do
    editor.send_keys("One", :enter, "Two")
    # As choosing a date leaves things, without waiting on the calendar to fade.
    page.execute_script("document.activeElement.blur(); getSelection().removeAllRanges();")
    add_prompt
    expect(editor_html).to eq "<p>One</p><p>Two</p><p><b>What's surprised you &amp; yours?</b></p><p><br></p>"
  end

  it "is kept in the draft" do
    add_prompt
    expect(page).to have_content("Draft saved")

    visit new_entry_path
    expect(page).to have_content("Restored your unsaved draft.")
    expect(editor).to have_content(question)
    accept_confirm { click_button "Start over" }
    expect(editor).to have_no_content(question)
  end
end
