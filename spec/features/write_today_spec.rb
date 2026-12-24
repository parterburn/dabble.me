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

  it "shows another prompt each time the light bulb is opened, and saves the one that's showing" do
    click_button "Writing prompt"
    first = find("[data-prompt]").text
    2.times { click_button "Writing prompt" }
    second = find("[data-prompt]").text
    expect(second).not_to eq first

    find_by_id("today-entry-body").set("A fox on the porch.")
    click_button "Save"

    expect(page).to have_content("A fox on the porch.")
    expect(user.entries.reorder(:id).last.inspiration.body).to eq second
  end

  it "saves no prompt when the light bulb is closed again" do
    2.times { click_button "Writing prompt" }
    expect(page).to have_no_css("[data-prompt]")
    find_by_id("today-entry-body").set("Quiet day.")
    click_button "Save"

    expect(page).to have_content("Quiet day.")
    expect(user.entries.reorder(:id).last.inspiration).to be_nil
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
