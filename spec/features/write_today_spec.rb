# frozen_string_literal: true

require "rails_helper"

# Write on a Free account (entries/new_today), in a browser: the light bulb, templates and saving.
RSpec.describe "Write on a Free account", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "Free") }

  before do
    Inspiration.create!(category: "Question", body: "What surprised you today?")
    Inspiration.create!(category: "Question", body: "What did you learn today?")
    template = { "id" => "a", "name" => "Three things", "runs" => [{ "text" => "One\n\nTwo" }], "library" => nil }
    user.update!(app_settings_hash: EntryTemplates.store({}, [template]))
    FactoryBot.create(:entry, user: user, date: 1.week.ago)
    sign_in user
    visit new_entry_path
  end

  let(:body) { find_by_id("today-entry-body") }

  def prompt
    find_button(text: "you", exact: false).find(".j-question").text
  end

  it "shows another prompt each time the light bulb is opened, and adds one with a tap" do
    click_button "Writing prompt"
    first = prompt
    2.times { click_button "Writing prompt" }
    second = prompt
    expect(second).not_to eq first

    click_button second
    expect(page).to have_no_css(".j-question")
    expect(page).to have_no_select("Start from a template")
    page.active_element.send_keys("A fox on the porch.")
    click_button "Save"

    expect(page).to have_content("A fox on the porch.")
    entry = user.entries.reorder(:id).last
    expect(entry.body).to eq "<p>#{second}\n<br />A fox on the porch.</p>"
    expect(entry.inspiration_id).to be_nil
  end

  it "says there are templates to someone with none, until it's put away" do
    user.update!(app_settings_hash: {})
    visit new_entry_path
    expect(page).to have_link("Start from a template")
    body.send_keys("A fox")
    expect(page).to have_no_link("Start from a template")
    body.send_keys([:control, "a"], :backspace)
    click_button "Writing prompt"
    expect(page).to have_no_link("Start from a template")
    click_button "Writing prompt"
    click_button "Don't show this tip again"
    expect(page).to have_no_link("Start from a template")
    Timeout.timeout(5) { sleep 0.1 until user.reload.app_settings_hash["template_hint_dismissed"] }
  end

  it "saves on Cmd+Enter or Ctrl+Enter" do
    body.send_keys("A fox on the porch.", [:control, :enter])
    expect(page).to have_content("A fox on the porch.")
    expect(page).to have_no_css("#today-entry-form")
    expect(user.entries.reorder(:id).last.body).to eq "<p>A fox on the porch.</p>"
  end

  it "takes Cmd+Enter in a template too" do
    visit new_entry_template_path
    fill_in "Name", with: "Evening"
    find(".note-editable").send_keys("Best part of today", [:control, :enter])
    expect(page).to have_no_css("#entry-template-form")
    expect(EntryTemplates.list(user.reload.app_settings_hash).last).to include("name" => "Evening", "runs" => [{ "text" => "Best part of today" }])
  end

  it "keeps the prompt that Today showed behind the light bulb, first in line" do
    visit today_path
    question = find("h2", text: "Today's prompt").find(:xpath, "following-sibling::p").text
    click_link "Write Today's Entry"
    expect(page).to have_button("Writing prompt", exact: false)
    expect(page).to have_no_css(".j-question")

    click_button "Writing prompt"
    expect(prompt).to eq question
  end

  it "has the prompt in it, ready to answer, when that was tapped on Today" do
    visit today_path
    question = find("h2", text: "Today's prompt").find(:xpath, "following-sibling::p").text
    click_link question
    expect(page).to have_field("today-entry-body", with: "#{question}\n")
    click_button "Writing prompt"
    expect(prompt).not_to eq question

    # Left without an answer, it isn't kept as a draft.
    sleep 0.6 # longer than a draft waits
    visit new_entry_path
    expect(page).to have_field("today-entry-body", with: "")
    expect(page).to have_no_content("Restored your unsaved draft.")

    visit today_path
    click_link question
    expect(page).to have_field("today-entry-body", with: "#{question}\n")
    page.active_element.send_keys("A fox on the porch.")
    click_button "Save"
    expect(page).to have_content("A fox on the porch.")
    expect(user.entries.reorder(:id).last.body).to include(question, "A fox on the porch.")
  end

  it "adds a prompt under the line the writer is on" do
    body.set("One\nTwo")
    page.execute_script("document.getElementById('today-entry-body').setSelectionRange(1, 1)")
    click_button "Writing prompt"
    question = prompt
    click_button question
    page.active_element.send_keys("Answer")
    expect(body.value).to eq "One\n\n#{question}\nAnswer\n\nTwo"
  end

  it "offers templates only while nothing is written" do
    select "Three things", from: "Start from a template"
    expect(find_by_id("today-entry-body").value).to eq "One\n\nTwo"
    expect(page).to have_no_select("Start from a template")

    find_by_id("today-entry-body").set("")
    find_by_id("today-entry-body").send_keys("a", :backspace)
    expect(page).to have_select("Start from a template")
  end
end
