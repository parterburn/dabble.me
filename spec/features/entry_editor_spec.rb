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
      page.execute_script("document.querySelector('#entry-tools [aria-label=Bold]').focus()")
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

    it "adds every match at once with the sparkles, which one undo takes back" do
      write(today - 2, "At the #beach")
      page.refresh
      click_button "Tags"
      expect(page).to have_button("#Leo")
      expect(page).to have_no_css("#entry-tag-matches")

      editor.click
      type "Maya and Leo ran. Leo won."
      click_button "Add #Leo and #Maya"
      expect(html).to eq("<p>#Maya and #Leo ran. Leo won.</p>")
      expect(page).to have_no_css("#entry-tag-matches")
      expect(page).to have_no_css(".tooltip")
      expect(page).to have_button("#beach")

      editor.send_keys([:control, "z"])
      expect(editor).to have_text("Maya and Leo ran. Leo won.", exact: true)
      expect(page).to have_css("#entry-tag-matches")
    end

    it "adds them with Cmd+Option+3 or Ctrl+Alt+3, with the row closed too, and opens it when there are none" do
      type "Leo ran", [:control, :alt, "3"]
      expect(editor).to have_text("#Leo ran", exact: true)
      expect(page).to have_no_css("#entry-tags")
      type " fast"
      expect(editor).to have_text("#Leo ran fast", exact: true)

      type [:control, :alt, "3"]
      expect(page).to have_css("#entry-tags")
      expect(editor).to have_text("#Leo ran fast", exact: true)

      editor.click
      type " with Maya"
      find_button("Add #Maya").hover
      expect(page).to have_css(".tooltip", text: "Add #Maya Ctrl+Alt+3")
    end

    it "leaves AltGr+3 to type its character" do
      type "Leo"
      left = page.evaluate_script(<<~JS)
        document.activeElement.dispatchEvent(new KeyboardEvent("keydown", { code: "Digit3", key: "#", ctrlKey: true, altKey: true, modifierAltGraph: true, bubbles: true, cancelable: true }))
      JS
      expect(left).to be(true)
      expect(page).to have_no_css("#entry-tags")
      expect(editor).to have_text("Leo", exact: true)
    end

    it "keeps the field and the sparkles as tall as the tags" do
      type "With Leo"
      click_button "Tags"
      expect(page).to have_button("Add #Leo")
      heights = page.evaluate_script("['#entry-tag-find', '#entry-tag-matches', '#entry-tag-list button'].map(function(part) { return document.querySelector(part).offsetHeight; })")
      expect(heights.uniq.size).to eq(1), heights.inspect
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

  it "says there are templates to someone with none, only while nothing is written" do
    visit new_entry_path(day: today.iso8601)
    expect(page).to have_link("Start from a template")
    type "Pancakes"
    expect(page).to have_no_link("Start from a template")
    type [:control, "a"], :backspace
    expect(page).to have_link("Start from a template")

    attach_file "entry_image", Rails.root.join("public/apple-touch-icon.png"), make_visible: true
    expect(page).to have_no_link("Start from a template") # following it would lose the photo
    click_button "Remove apple-touch-icon.png"

    click_link "Start from a template"
    within("li", text: "One-One-One") { click_button "Add" }
    click_button "Use this template"
    expect(editor.text).to be_present
  end

  it "goes to Templates with the day that was picked, and back" do
    visit new_entry_path(day: today.iso8601)
    day = today - 3
    page.execute_script("$('.pickadate').pickadate('picker').set('select', '#{day.iso8601}', { format: 'yyyy-mm-dd' })")
    expect(page).to have_css("#template-hint a[href*='write_day=#{day.iso8601}']")
    click_link "Start from a template"
    click_link "Back to your entry"
    expect(page).to have_css("#entry-editor[data-date='#{day.iso8601}']")
  end

  it "opens the template library from the light bulb in a new tab, and offers what was added there" do
    Inspiration.create!(category: "Question", body: "What surprised you today?")
    visit new_entry_path(day: (today - 3).iso8601)
    click_button "Writing prompt"
    library = window_opened_by { click_link "View Template Library" }
    within_window(library) do
      within("li", text: "One-One-One") { click_button "Add" }
      expect(page).to have_content("One-One-One added.")
    end
    library.close
    # A headless browser's tabs are all visible, so it's told.
    page.execute_script("document.dispatchEvent(new Event('visibilitychange'))")
    expect(page).to have_button("Use this template")
    expect(page).to have_css("#entry-editor[data-date='#{(today - 3).iso8601}']")

    click_button "Writing prompt"
    window_opened_by { click_link "View Template Library" }.close
    editor.click
    type "Pancakes"
    page.execute_script("document.dispatchEvent(new Event('visibilitychange'))")
    expect(editor.text).to eq("Pancakes")
  end

  it "puts the hint about templates away for good, and leaves the cursor in the words" do
    visit new_entry_path(day: today.iso8601)
    editor.click
    click_button "Don't show this tip again"
    expect(page).to have_no_link("Start from a template")
    type "Pancakes"
    expect(editor.text).to eq("Pancakes")
    type [:control, "a"], :backspace
    expect(page).to have_no_link("Start from a template")

    Timeout.timeout(5) { sleep 0.1 until user.reload.app_settings_hash["template_hint_dismissed"] }
    visit new_entry_path(day: today.iso8601)
    expect(page).to have_css("#entry-editor")
    expect(page).to have_no_css("#template-hint", visible: :all)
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

  describe "on a phone" do
    before { page.current_window.resize_to(390, 844) }
    after { page.current_window.resize_to(1400, 1400) }

    it "keeps the formats in a row that Format opens, and puts away" do
      visit new_entry_path(day: today.iso8601)
      expect(page).to have_no_button("Bold")
      click_button "Link"
      expect(page).to have_field("Link address").and have_no_button("Bold")
      click_button "Link"
      click_button "Format"
      click_button "Bold"
      type "Loud"
      expect(html).to match(%r{<(b|strong)>Loud</\1>})
      expect(page).to have_button("Bold")

      click_button "Format"
      expect(page).to have_no_button("Bold")
      page.execute_script("document.querySelector('#entry-format').focus()")
      type :arrow_right
      expect(page.active_element["aria-label"]).to eq("Link")
    end

    it "shows the photo card only once there's a photo" do
      visit new_entry_path(day: today.iso8601)
      expect(page).to have_no_css(".entry-editor__photos")
      page.driver.browser.find_element(id: "entry_image").send_keys(Rails.root.join("public/favicon-32x32.png").to_s) # its card is hidden
      expect(page).to have_css(".entry-editor__photos .photo-picker__thumb")
      click_button "Remove favicon-32x32.png"
      expect(page).to have_no_css(".entry-editor__photos")
    end

    it "says nothing of a draft unless it can't be kept" do
      visit new_entry_path(day: today.iso8601)
      type "Half a thought"
      expect(page).to have_css(".j-draft-status:not([hidden])", visible: :all)
      expect(page).to have_no_content("Draft saved")

      page.execute_script("Storage.prototype.setItem = function() { throw new Error('full'); }")
      type " more"
      expect(page).to have_content("Draft not saved. Tap Save to keep your words.")
    end
  end

  it "has the tools over the words on a phone too, and what they open" do
    write(today - 3, "Ran with #Leo")
    page.current_window.resize_to(390, 844)
    visit new_entry_path(day: today.iso8601)
    type "Leo ran"
    click_button "Tags"
    expect(page).to have_button("#Leo")
    tops = page.evaluate_script(<<~JS)
      [".entry-editor__bar", "#entry-tools", "#entry-rows", ".note-editable"]
        .map(function(part) { return document.querySelector(part).getBoundingClientRect().top; })
    JS
    expect(tops).to eq(tops.sort)
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  describe "the date" do
    def pick(date)
      page.execute_script("$('.pickadate').pickadate('picker').set('select', arguments[0], { format: 'yyyy-mm-dd' })", date.iso8601)
    end

    def day
      find(".j-date-long", visible: :all).text(:all)
    end

    it "changes the question, or opens the day's entry" do
      write(today - 1, "<p>Pancakes</p>")
      visit new_entry_path(day: today.iso8601)
      expect(page).to have_content("How has today been?")

      pick(today - 2)
      expect(page).to have_content("How was #{(today - 2).strftime('%A, %B %-d')}?")
      expect(page).to have_css("h1", text: "New Entry", visible: :all)

      pick(today - 1)
      expect(editor).to have_text("Pancakes")
      expect(page).to have_css("h1", text: "Edit Entry", visible: :all)
      expect(page).to have_current_path(new_entry_path(day: (today - 1).iso8601))
      expect(day).to eq((today - 1).strftime("%A, %B %-d, %Y"))
      type " and jam"
      expect(html).to eq("<p>Pancakes and jam</p>")

      # Write's date is the day to write about: it never moves the entry.
      pick(today - 2)
      expect(page).to have_css("h1", text: "New Entry", visible: :all)
      expect(editor).to have_text("and jam").and have_no_text("Pancakes")
      click_button "Save"
      expect(page).to have_content("Entry created successfully!")
      expect(user.entries.reorder(:date).map { |entry| [entry.date.to_date, ActionController::Base.helpers.strip_tags(entry.body).strip] })
        .to eq([[today - 2, "and jam"], [today - 1, "Pancakes"]])
    end

    it "takes the words and photos so far to the day's entry" do
      entry = write(today - 1, "<p>Pancakes</p>")
      visit new_entry_path(day: today.iso8601)
      type "Snow by noon"
      expect(page).to have_content("Draft saved")
      page.execute_script(<<~JS)
        var files = new DataTransfer();
        files.items.add(new File(["x"], "snow.png", { type: "image/png" }));
        document.querySelector(".note-editable").dispatchEvent(new DragEvent("drop", { dataTransfer: files, bubbles: true, cancelable: true }));
      JS
      expect(page).to have_css(".photo-picker__thumb", count: 1)

      pick(today - 1)
      expect(editor).to have_text("Pancakes").and have_text("Snow by noon")
      expect(html).to eq("<p>Pancakes</p><hr><p>Snow by noon</p>")
      expect(page).to have_css(".photo-picker__thumb", count: 1)
      expect(page.evaluate_script("document.getElementById('entry_image').files[0].name")).to eq("snow.png")
      expect(entry.reload.body).to eq("<p>Pancakes</p>")
      expect(page).to have_content("Draft saved")
      expect(stored_drafts).to eq(1)

      # The wrong day: they go along to the next one.
      pick(today - 3)
      expect(page).to have_css("h1", text: "New Entry", visible: :all)
      expect(editor).to have_text("Snow by noon")
      expect(html).to eq("<p>Snow by noon</p>")
      expect(page).to have_css(".photo-picker__thumb", count: 1)
    end

    it "has writing prompts for a day's entry too, which go at its end" do
      Inspiration.create!(category: "Question", body: "What made you laugh?")
      write(today - 1, "<p>Pancakes</p>")
      visit new_entry_path(day: (today - 1).iso8601)
      click_button "Writing prompt"
      click_button "What made you laugh?"
      type "Leo"
      expect(html).to match(%r{\A<p>Pancakes</p><p><b>What made you laugh\?</b></p><p>Leo(<br>)?</p>\z})
    end

    it "takes what's added to an emailed entry along too" do
      write(today - 1, "Pancakes<br><br>and jam")
      visit new_entry_path(day: (today - 1).iso8601)
      type :enter, "Snow by noon"
      pick(today - 2)
      expect(page).to have_css("h1", text: "New Entry", visible: :all)
      expect(editor).to have_text("Snow by noon").and have_no_text("jam")
    end

    it "can be saved after going back to the day before the other one opened" do
      entry = write(today - 1, "<p>Pancakes</p>")
      visit new_entry_path(day: (today - 1).iso8601)
      type " and jam"
      page.execute_script(<<~JS, (today - 2).iso8601, (today - 1).iso8601)
        var picker = $('.pickadate').pickadate('picker');
        picker.set('select', arguments[0], { format: 'yyyy-mm-dd' });
        picker.set('select', arguments[1], { format: 'yyyy-mm-dd' });
      JS
      click_button "Save"
      expect(page).to have_content("Entry successfully updated!")
      expect(entry.reload.body).to include("Pancakes and jam")
      expect(entry.date.to_date).to eq(today - 1)
    end

    it "keeps what the entry gained while Write was open" do
      entry = write(today - 1, "<p>Pancakes</p>")
      visit new_entry_path(day: (today - 1).iso8601)
      type :enter, "Snow by noon"
      entry.update!(body: "<p>Pancakes</p><hr><p>From an email</p>")
      click_button "Save"
      expect(page).to have_content("Entry successfully updated!")
      expect(entry.reload.body).to eq("<p>Pancakes</p><hr><p>From an email</p><hr><p>Snow by noon</p>")
    end

    it "shows both versions when the entry changed and so did its earlier words, and saves what's left" do
      entry = write(today, "<p>Pancakes</p>")
      visit new_entry_path(day: today.iso8601)
      editor.send_keys([:control, :home], "Late ")
      entry.update!(body: "<p>Pancakes</p><hr><p>From an email</p>")
      click_button "Save"

      expect(page).to have_css("#error_explanation", text: "your changes aren't saved yet")
      expect(page).to have_css(".note-editable", text: /From an email.*Late Pancakes/m)
      expect(entry.reload.body).to eq("<p>Pancakes</p><hr><p>From an email</p>")

      # It gains words once more: nothing written is dropped by a second Save, or by the one after it.
      entry.update!(body: "<p>Pancakes</p><hr><p>From an email</p><hr><p>From the phone</p>")
      click_button "Save"
      expect(page).to have_css(".note-editable", text: /From the phone.*Late Pancakes/m)
      expect(page).to have_css("#error_explanation", text: "your changes aren't saved yet")
      expect(entry.reload.body).not_to include("Late Pancakes")

      click_button "Save"
      expect(page).to have_text("Entry successfully updated!")
      expect(entry.reload.body).to include("From an email", "From the phone", "Late Pancakes")
      expect(stored_drafts).to eq(0)
    end

    it "stays on an entry whose own words were changed" do
      write(today - 1, "<p>Pancakes</p>")
      visit new_entry_path(day: (today - 1).iso8601)
      editor.send_keys([:control, :home], "Late ")
      pick(today - 2)
      expect(page).to have_css("[role=alert]", text: "Save your changes to this entry first, then pick another day.")
      expect(day).to eq((today - 1).strftime("%A, %B %-d, %Y"))
      expect(editor).to have_text("Late Pancakes")
      expect(page).to have_button("Save", disabled: false)
    end

    it "moves an entry from Edit, and says when it joins another" do
      entry = write(today - 1, "<p>Pancakes</p>")
      write(today - 2, "<p>Soup</p>")
      visit edit_entry_path(entry)
      pick(today - 2)
      expect(page).to have_content("You've already written on this day. This goes at the end of that entry.")
      pick(today - 3)
      expect(page).to have_no_content("You've already written on this day.")
      click_button "Save"
      expect(page).to have_content("Entry successfully updated!")
      expect(entry.reload.date.to_date).to eq(today - 3)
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

    it "closes the day's calendar for good, even while it's still opening" do
      visit new_entry_path(day: today.iso8601)
      open_later = page.evaluate_async_script(<<~JS)
        const done = arguments[0];
        const picker = $(".pickadate").pickadate("picker");
        picker.open();
        setTimeout(function() {
          document.body.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", keyCode: 27, bubbles: true }));
          setTimeout(function() { done(picker.get("open")); }, 500);
        }, 60);
      JS
      expect(open_later).to be(false)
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

  describe "a list, as it's typed" do
    before { visit new_entry_path(day: today.iso8601) }

    it "starts from a bullet and a space, goes on with Enter and ends on an empty line" do
      type "- Milk", :enter, "Eggs", :enter, :enter, "Done"
      expect(html).to eq("<ul><li>Milk</li><li>Eggs</li></ul><p>Done</p>")
      expect(page).to have_css("button[aria-label='Bulleted list'][aria-pressed='false']")

      type :enter, "* One", :enter, :enter, "• Two"
      expect(html).to eq("<ul><li>Milk</li><li>Eggs</li></ul><p>Done</p><ul><li>One</li><li>Two</li></ul>")

      type [:control, :enter]
      expect(page).to have_content("Entry created successfully!")
      expect(user.entries.sole.body).to include("<ul><li>Milk</li><li>Eggs</li></ul>")
    end

    it "starts from a 1 and a period, and goes on from the list right above" do
      type "1. Wake", :enter, "Run", :enter, :enter, "2. No", :enter, "3. Rest"
      expect(html).to eq("<ol><li>Wake</li><li>Run</li></ol><p>2. No</p><p>3. Rest</p>")

      type :enter, "- Tea", :enter, :enter, "1. Bed"
      expect(html).to end_with("<ul><li>Tea</li></ul><ol><li>Bed</li></ol>")
      type :enter, :enter, "2. Sleep"
      expect(html).to end_with("<ol><li>Bed</li><li>Sleep</li></ol>")
      type :enter, :enter, "1. Again"
      expect(html).to end_with("<ol><li>Bed</li><li>Sleep</li></ol><ol><li>Again</li></ol>")
    end

    it "takes the words that are on the line, and any format turned on for it" do
      type "Milk", :home, "- "
      expect(html).to eq("<ul><li>Milk</li></ul>")

      page.execute_script("document.querySelector('.note-editable').innerHTML = '<p>See <a href=\"https://example.com\">this</a></p>'")
      editor.send_keys([:control, :home], "- ", "Now ")
      expect(html).to match(%r{\A<ul><li>Now(&nbsp;| )See <a href="https://example.com">this</a></li></ul>\z})

      type [:control, :end], :enter, :enter
      click_button "Bold"
      type "1. Loud"
      expect(html).to match(%r{</ul><ol><li><(b|strong)>Loud</\1></li></ol>\z})
    end

    it "is only for a marker at the start of a line of plain text" do
      type "Out at 5 - 6 or 1. so", :enter, "2024. A year", :enter, "-5 out", :enter, "- ", "1. - x"
      expect(page).to have_css(".note-editable li", count: 1, text: "1. - x")
      expect(page).to have_css(".note-editable p", count: 3)
    end

    it "leaves lists and quotes alone, with paragraphs inside them too" do
      ["<ul><li><p>Milk</p></li></ul>", "<ol><li>Milk</li></ol>", "<blockquote><p>Milk</p></blockquote>"].each do |body|
        page.execute_script("document.querySelector('.note-editable').innerHTML = arguments[0]", body)
        editor.send_keys([:control, :home], "- ")
        expect(html.gsub("&nbsp;", " ")).to eq(body.sub("Milk", "- Milk"))
      end
    end

    it "gives back what was typed with one undo, or Backspace right after" do
      [[:control, "z"], :backspace].each do |key|
        type "Fox", :enter, "- "
        expect(html).to eq("<p>Fox</p><ul><li><br></li></ul>")
        type key, "he said"
        expect(html).to match(%r{\A<p>Fox</p><p>-(&nbsp;| )he said</p>\z})
        type [:control, "a"], :backspace
      end

      type "Milk", :home, "1. ", :backspace
      expect(editor.text).to eq("1. Milk")
    end

    it "leaves Backspace alone once there's more on the line" do
      type "- Milk", :enter, "Eg", :backspace, :backspace, :backspace, "!"
      expect(html).to eq("<ul><li>Milk!</li></ul>")
    end

    it "works in an entry with no paragraphs of its own" do
      page.execute_script("document.querySelector('.note-editable').innerHTML = ''")
      type "- Milk"
      expect(html).to eq("<ul><li>Milk</li></ul>")
    end
  end

  it "keeps only the basic keyboard shortcuts" do
    visit new_entry_path(day: today.iso8601)
    type "Fox", [:control, "a"], [:control, "b"], [:control, "i"], [:control, "u"]
    expect(html).to match(%r{\A<p><(b|strong)><(i|em)><u>Fox</u></\2></\1></p>\z})
    type [:control, "u"], [:control, "i"], [:control, "b"]
    expect(html).to eq("<p>Fox</p>")

    # As they'd come from either kind of computer, whatever the browser itself would do with them.
    unchanged = page.evaluate_script(<<~JS)
      (function() {
        var node = document.querySelector(".note-editable");
        [76, 69, 82, 74, 83, 55, 56, 219, 221, 220, 48, 49, 50, 51, 52, 53, 54, 13].forEach(function(code) {
          [true, false].forEach(function(shift) {
            if (code === 13 && shift) { return; }
            node.dispatchEvent(new KeyboardEvent("keydown", { keyCode: code, ctrlKey: true, shiftKey: shift, bubbles: true, cancelable: true }));
          });
        });
        return node.innerHTML;
      })()
    JS
    expect(unchanged).to eq("<p>Fox</p>")
    expect(page.evaluate_script("Object.keys($.summernote.options.keyMap.mac)")).to contain_exactly("ESC", "ENTER", "CMD+Z", "CMD+SHIFT+Z", "TAB", "SHIFT+TAB", "CMD+B", "CMD+I", "CMD+U")

    type [:control, "k"]
    expect(page).to have_field("Link address", focused: true)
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
    expect(editor).to have_text("Pancakes")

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
      expect(page).to have_css("h1", text: "Edit Entry", visible: :all)
      expect(html).to include("Pancakes")
      click_button "Save"
      expect(page).to have_content("Entry successfully updated!")
      expect(user.entries.sole.body.scan("Pancakes").size).to eq(1)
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
