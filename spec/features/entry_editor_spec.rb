# frozen_string_literal: true

require "rails_helper"

# Write and Edit on PRO (entries/_editor), in a browser.
RSpec.describe "The entry editor", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:today) { Time.current.in_time_zone(user.send_timezone).to_date }
  let(:editor) { find(".note-editable") }

  def html
    page.evaluate_script("document.querySelector('.note-editable').innerHTML")
  end

  def write(date, body)
    FactoryBot.create(:entry, user: user, date: date, body: body)
  end

  def type(*keys)
    page.active_element.send_keys(*keys)
  end

  def stored_drafts
    page.evaluate_script("Object.keys(localStorage).filter(function(name) { return name.startsWith('draft:'); }).length")
  end

  before { sign_in user }

  describe "the toolbar" do
    before { visit new_entry_path(day: today.iso8601) }

    it "turns formats on and off for what's typed next, and shows which are on" do
      click_button "Bold"
      expect(page).to have_css("button[aria-label='Bold'][aria-pressed='true']")
      type "Loud"
      click_button "Bold"
      expect(page).to have_css("button[aria-label='Bold'][aria-pressed='false']")
      type " quiet"
      expect(html).to match(%r{<(b|strong)>Loud</\1>(&nbsp;| )quiet})

      type :enter
      click_button "Bulleted list"
      type "First"
      expect(html).to include("<ul>", "First")
      expect(page).to have_css("button[aria-label='Bulleted list'][aria-pressed='true']")
    end

    it "is one stop for Tab, with the arrow keys between its buttons" do
      page.execute_script("document.querySelector('#entry-tools button').focus()")
      type :arrow_right
      expect(page.active_element["aria-label"]).to eq("Italic")
      type :home, :arrow_left
      expect(page.active_element["aria-label"]).to eq("Tags") # there are no prompts here
      type :tab
      expect(page).to have_no_css("#entry-tools :focus")
    end

    it "links the selected words, then changes and removes the link" do
      type "Dabble Me", [:control, "a"]
      click_button "Link"
      expect(page.active_element[:id]).to eq("entry-link-address")
      type "example.com", :enter
      expect(html).to include('href="https://example.com"', ">Dabble Me</a>")
      expect(page).to have_no_field("Link address")

      click_button "Edit link"
      fill_in "Link address", with: "mailto:fox@example.com"
      click_button "Update"
      expect(html).to include('href="mailto:fox@example.com"')

      click_button "Edit link"
      fill_in "Link address", with: 'example.com/a "b"%20c'
      click_button "Update"
      expect(html).to include('href="https://example.com/a%20%22b%22%20c"')

      click_button "Edit link"
      click_button "Remove"
      expect(html).to include("Dabble Me")
      expect(editor).to have_no_css("a")
    end

    it "adds an address by itself when nothing is selected, and goes back to the text on Escape" do
      type "See "
      type [:control, "k"]
      type "example.com/fox", :enter
      expect(html).to match(%r{See(&nbsp;| )<a [^>]*href="https://example.com/fox"[^>]*>example.com/fox</a>})

      click_button "Tags"
      find_by_id("entry-tag-find").send_keys(:escape)
      expect(page).to have_no_css("#entry-tags")
      expect(page.active_element[:class]).to include("note-editable")
    end
  end

  describe "tags" do
    before do
      write(today - 1, "Ran with #Leo and #Maya")
      visit new_entry_path(day: today.iso8601)
    end

    it "marks a name that's in the entry, adds the others at the end, and takes new ones" do
      type "Pancakes with Leo"
      click_button "Tags"
      click_button "#Leo"
      expect(editor).to have_text("Pancakes with #Leo")
      expect(page).to have_no_button("#Leo")
      click_button "#Maya"
      expect(editor).to have_text("Pancakes with #Leo #Maya")

      fill_in "Find or add a tag", with: "two words!\n"
      expect(page).to have_content("Tags are letters and numbers, with no spaces.")
      fill_in "Find or add a tag", with: "breakfast\n"
      expect(editor).to have_text("#Maya #breakfast")
    end

    it "finishes the one being typed" do
      type "With #ma"
      within("#entry-typing") { expect(page).to have_button("#Maya") }
      type :tab
      expect(editor).to have_text("With #maya")
      expect(page).to have_no_css("#entry-typing")
    end
  end

  it "starts writing from a tap anywhere in the white space" do
    visit new_entry_path(day: today.iso8601)
    corners = page.evaluate_script(<<~JS)
      (function(space) {
        return [[space.left + 4, space.top + 4], [space.right - 4, space.top + 4], [space.left + 4, space.bottom - 4],
                [(space.left + space.right) / 2, space.bottom - 4]];
      })(document.getElementById("entry-text").getBoundingClientRect())
    JS

    corners.each do |x, y|
      page.execute_script("document.activeElement.blur()")
      page.driver.browser.action.move_to_location(x.round, y.round).click.perform
      expect(page).to have_css(".note-editable:focus")
    end
  end

  it "says tags will be there when there are none yet" do
    visit new_entry_path
    click_button "Tags"
    expect(page).to have_content("Tags you use will be here.")
  end

  it "offers templates only while nothing is written" do
    user.update!(app_settings_hash: EntryTemplates.store({}, [
      { "id" => "a", "name" => "One thing", "runs" => [{ "text" => "One\n" }], "library" => nil },
      { "id" => "b", "name" => "Three things", "runs" => [{ "text" => "Went well", "bold" => true }, { "text" => "\n\n" }, { "text" => "Went badly", "bold" => true }, { "text" => "\n" }], "library" => nil }
    ]))
    visit new_entry_path(day: today.iso8601)
    find_field("Template", visible: :all).select("Three things") # it's see-through, over the name and the first words
    expect(page).to have_content("Went well · Went badly")
    click_button "Use this template"
    type "Pancakes"
    expect(editor.text).to match(/Went well\s+Pancakes\s+Went badly/)
    expect(page).to have_no_button("Use this template")

    type [:control, "a"], :backspace
    expect(page).to have_select("Template", selected: "Three things", visible: :all)
  end

  it "keeps the words and the photos where they are when the template goes" do
    user.update!(app_settings_hash: EntryTemplates.store({}, [{ "id" => "a", "name" => "One thing", "runs" => [{ "text" => "One\n" }], "library" => nil }]))
    tops = "['.note-editable', '.entry-editor__photos'].map(function(part) { return document.querySelector(part).getBoundingClientRect().top; })"

    [[1280, 800], [390, 844]].each do |size|
      page.current_window.resize_to(*size)
      visit new_entry_path(day: today.iso8601)
      expect(page).to have_button("Use this template")
      before = page.evaluate_script(tops)

      editor.click
      type "Pancakes"
      expect(page).to have_no_button("Use this template")
      expect(page.evaluate_script(tops)).to eq(before), size.first.to_s
      type [:control, "a"], :backspace
    end
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  describe "the date" do
    it "changes the question, and says when the day has an entry already" do
      write(today - 1, "Pancakes")
      visit new_entry_path(day: today.iso8601)
      expect(page).to have_content("How has today been?")
      expect(page).to have_no_content("You've already written on this day.")

      page.execute_script("$('.pickadate').pickadate('picker').set('select', arguments[0], { format: 'yyyy-mm-dd' })", (today - 1).iso8601)
      expect(page).to have_content("How was yesterday?")
      expect(page).to have_content("You've already written on this day. This goes at the end of that entry.")
      expect(page).to have_css(".j-date-long", text: (today - 1).strftime("%A, %B %-d, %Y"), visible: :all)

      page.execute_script("$('.pickadate').pickadate('picker').set('select', arguments[0], { format: 'yyyy-mm-dd' })", (today - 2).iso8601)
      expect(page).to have_content("How was #{(today - 2).strftime('%A, %B %-d')}?")
      expect(page).to have_no_content("You've already written on this day.")
    end
  end

  describe "Cancel" do
    it "leaves at once when there's nothing to lose" do
      visit today_path
      visit new_entry_path
      click_link "Cancel"
      expect(page).to have_current_path(today_path)
    end

    it "asks whether to keep a draft when there is" do
      visit new_entry_path(day: today.iso8601)
      type "Half a thought"
      click_link "Cancel"
      click_button "Save Draft"
      expect(page).to have_current_path(today_path)
      expect(stored_drafts).to eq(1)

      visit new_entry_path
      expect(editor).to have_text("Half a thought")
      click_link "Cancel"
      click_button "Discard"
      expect(page).to have_current_path(today_path)
      expect(stored_drafts).to eq(0)
    end
  end

  describe "Escape" do
    let(:menu) { "#entry-leave:popover-open" }

    it "is Cancel, which leaves at once when there's nothing to lose" do
      visit today_path
      visit new_entry_path
      type :escape
      expect(page).to have_current_path(today_path)
    end

    it "asks before it leaves words, and goes back to them where the writer was" do
      visit new_entry_path(day: today.iso8601)
      type "A fox", :left, :left, :escape
      expect(page).to have_css(menu)
      type " ", :enter # a stray key chooses nothing
      expect(page).to have_css(menu)

      type :escape
      expect(page).to have_no_css(menu)
      type "big "
      expect(editor).to have_text("A fbig ox")

      type :escape, :tab
      expect(page.active_element.text).to eq("Save Draft")
      type :enter
      expect(page).to have_no_css("#entry-editor")
      visit new_entry_path(day: today.iso8601)
      expect(editor).to have_text("A fbig ox")
    end

    it "closes what's open first, one thing at a time" do
      write(today - 3, "<p>#fox</p>")
      visit new_entry_path(day: today.iso8601)
      type "One #f"
      expect(page).to have_css("#entry-typing button")
      type :escape
      expect(page).to have_no_css("#entry-typing button")
      expect(page).to have_no_css(menu)

      type "ish "
      click_button "Link"
      editor.click
      type :escape
      expect(page).to have_no_field("Link address")
      expect(page).to have_no_css(menu)

      page.execute_script("$('.pickadate').pickadate('picker').open()")
      expect(page).to have_css(".picker--opened")
      page.find("body").send_keys(:escape)
      expect(page).to have_no_css(".picker--opened")
      expect(page).to have_no_css(menu)

      type :escape
      expect(page).to have_css(menu)
    end
  end

  it "takes both keys on a Free account, where Edit changes only the date" do
    user.update!(plan: "Free")
    entry = write(today - 3, "<p>One</p>")
    visit edit_entry_path(entry)
    page.execute_script("$('.pickadate').pickadate('picker').set('select', '#{today - 2}', { format: 'yyyy-mm-dd' })")
    page.find("body").send_keys(:escape)
    expect(page).to have_css("#entry-leave:popover-open")
    page.active_element.send_keys(:escape)
    expect(page).to have_no_css("#entry-leave:popover-open")

    page.find("body").send_keys([:control, :enter])
    expect(page).to have_no_css("#entry-editor")
    expect(entry.reload.date.to_date).to eq(today - 2)
  end

  describe "Cmd+Enter or Ctrl+Enter" do
    it "saves, and adds no line to the entry" do
      visit new_entry_path(day: today.iso8601)
      type "The fox came back.", [:control, :enter]
      expect(page).to have_content("Entry created successfully!")
      expect(user.entries.sole.body).to eq("<p>The fox came back.</p>")

      visit edit_entry_path(user.entries.sole)
      expect(editor).to have_text("The fox came back.")
      editor.send_keys(" Twice.", [:meta, :enter])
      expect(page).to have_content("Entry successfully updated!")
      expect(user.entries.sole.body).to include("Twice.")
      expect(user.entries.sole.body).not_to include("<hr")
    end

    it "wants words or a photo first, like the button" do
      visit new_entry_path(day: today.iso8601)
      type [:control, :enter]
      expect(page).to have_content("Write a few words or add a photo first.")
      expect(user.entries).to be_empty
    end

    it "adds the tag that's typed in the tag row, and saves from there once it's empty" do
      visit new_entry_path(day: today.iso8601)
      type "One"
      click_button "Tags"
      fill_in "Find or add a tag", with: "fox"
      type [:control, :enter]
      expect(editor).to have_text("One #fox")
      type [:control, :enter]
      expect(page).to have_content("Entry created successfully!")
    end
  end

  it "stays when the browser can't keep the draft" do
    visit new_entry_path
    type "Half a thought"
    page.execute_script("Storage.prototype.setItem = function() { throw new Error('full'); }")
    click_link "Cancel"
    click_button "Save Draft"
    expect(page).to have_css("[role=alert]", text: "This browser couldn't keep a draft.")
    expect(editor).to have_text("Half a thought")
  end

  # webmcp.js, which leaves what an assistant drafted on another page for this one to pick up.
  it "takes an AI assistant's draft as text, with its day" do
    written = write(today - 3, "Pancakes")
    visit today_path
    body = "Snow <img src=x onerror='window.ran = true'>\n\nThen soup"
    page.execute_script("sessionStorage.setItem(arguments[0], JSON.stringify({ body: arguments[1], date: arguments[2] }))",
                        "dabbleWebmcpDraft", body, written.date.to_date.iso8601)
    visit new_entry_path
    expect(editor).to have_css("p", text: "Then soup")
    expect(editor).to have_text("Snow <img src=x onerror='window.ran = true'>")
    expect(page).to have_css(".j-date-long", text: written.date.strftime("%A, %B %-d, %Y"))
    expect(page).to have_content("You've already written on this day.")

    # Filling in the form's own field (toolparamdescription).
    page.execute_script(<<~JS)
      var field = document.getElementById("entry_entry");
      field.value = "Kept <b onclick='window.ran = true'>as text</b><img src=x onerror='window.ran = true'>\\n\\nThen tea";
      field.dispatchEvent(new Event("input", { bubbles: true }));
    JS
    expect(editor).to have_css("p", text: "Kept <b onclick='window.ran = true'>as text</b><img src=x onerror='window.ran = true'>")
    expect(editor).to have_css("p", text: "Then tea").and have_no_css("b, img")
    expect(page.evaluate_script("window.ran")).to be_nil
  end

  describe "Save" do
    it "can't happen twice by going back" do
      # A day by name: before 10 AM, Write picks yesterday, and today once that's written.
      visit new_entry_path(day: 3.days.ago.to_date.iso8601)
      type "Pancakes"
      click_button "Save"
      expect(page).to have_content("Entry created successfully!")
      page.go_back
      expect(page).to have_content("You've already written on this day.")
      expect(editor.text).to be_blank
    end

    it "wants words or a photo first" do
      visit new_entry_path
      click_button "Save"
      expect(page).to have_css("[role=alert]", text: "Write a few words or add a photo first.")
      type "Pancakes"
      expect(page).to have_no_css("[role=alert]")
      click_button "Save"
      expect(page).to have_content("Entry created successfully!")
      expect(user.entries.sole.body).to include("Pancakes")
    end

    it "doesn't delete an entry whose words are all gone" do
      entry = write(today, "<p>Pancakes</p>")
      visit edit_entry_path(entry)
      editor.send_keys([:control, "a"], :backspace)
      click_button "Save"
      expect(page).to have_content("There's nothing left to save. To delete this entry, cancel and choose Delete from its menu.")
      expect(entry.reload.body).to include("Pancakes")
    end
  end
end
