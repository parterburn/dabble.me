# frozen_string_literal: true

require "rails_helper"

# The page Write and Edit share on PRO, and what it looks up as it's used.
RSpec.describe "The entry editor", type: :request do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:other) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:entry) { write(user, Date.new(2026, 11, 10), "Pancakes with #Leo") }

  def page
    Capybara.string(response.body)
  end

  def write(writer, date, body)
    FactoryBot.create(:entry, user: writer, date: date, body: body)
  end

  it "asks for a sign-in before saying anything about a journal" do
    [entry_editor_tags_path, entry_editor_day_path(date: "2026-11-10")].each do |path|
      get path, headers: { Accept: "application/json" }
      expect(response).to have_http_status(:unauthorized), path
    end
  end

  it "lists the writer's own tags, the one used last first" do
    write(user, 3.days.ago, "#Leo and #run")
    write(user, 1.day.ago, "A slow #morning with #leo")
    write(user, 11.years.ago, "#Ancient")
    write(other, 1.day.ago, "#Secret")
    sign_in user

    get entry_editor_tags_path
    expect(response.parsed_body).to eq("tags" => %w[morning leo run])
  end

  it "says whether the writer has an entry on a day" do
    entry
    write(other, Date.new(2026, 11, 11), "Not theirs")
    sign_in user

    { "2026-11-10" => true, "2026-11-11" => false, "someday" => false, "" => false }.each do |date, written|
      get entry_editor_day_path(date: date)
      expect(response.parsed_body).to eq("written" => written), date
    end
  end

  it "is a page of its own, with Cancel and Save instead of the navigation" do
    sign_in user
    [new_entry_path, edit_entry_path(entry)].each do |path|
      get path
      expect(page).to have_css("main h1", text: /\A(New|Edit) Entry\z/)
      expect(page).to have_button("Save").and have_link("Cancel").and have_field("Entry date")
      expect(page).to have_no_css("header, footer, nav")
    end
  end

  it "opens the day's entry from Write when there is one" do
    sign_in user
    get new_entry_path(day: entry.date.to_date.iso8601)
    expect(page).to have_css("h1", text: "Edit Entry").and have_css("form[action='#{entry_path(entry)}'][data-writing=true]")
    expect(page).to have_field("entry[entry]")

    # Inside `entry`, which logs and Sentry leave out.
    expect(page).to have_css("#entry-added[name='entry[added]']", visible: :all)
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    expect(filter.filter("entry" => { "added" => "Snow by noon" }).to_s).not_to include("Snow")

    get new_entry_path(day: "2026-11-09")
    expect(page).to have_css("h1", text: "New Entry").and have_css("form[action='#{entries_path}']:not([data-writing])")

    get edit_entry_path(entry)
    expect(page).to have_css("form:not([data-writing])")
  end

  it "goes back, on Cancel, to the page it was opened from" do
    sign_in user
    day = day_entry_path(year: 2026, month: 11, day: 10)
    { search_path(term: "fox") => search_path(term: "fox"), nil => today_path, "https://evil.example/today" => today_path }.each do |from, to|
      get new_entry_path, headers: { Referer: from && URI.join("http://www.example.com", from).to_s }
      expect(page.find_link("Cancel")[:href]).to eq(to), from.inspect
    end

    { group_entries_path("photos") => group_entries_path("photos"), nil => day, edit_entry_path(entry) => day }.each do |from, to|
      get edit_entry_path(entry), headers: { Referer: from && "http://www.example.com#{from}" }
      expect(page.find_link("Cancel")[:href]).to eq(to), from.inspect
    end
  end

  it "shows a < or > in an entry as it was written" do
    sign_in user
    entry.update!(body: "<p>Use &lt;b&gt; for <b>bold</b></p>")
    get edit_entry_path(entry)

    expect(page).to have_field("entry[entry]", with: "<p>Use &lt;b&gt; for <b>bold</b></p>")
  end

  it "keeps the words of a save that failed, and says what's wrong" do
    sign_in user
    post entries_path, params: { entry: { date: "January 1, 1850", entry: "<p>Still here</p>" } }

    expect(page.find_by_id("error_explanation")).to have_content(/Date/)
    expect(page).to have_field("entry[entry]", with: "<p>Still here</p>")
  end

  it "keeps words the entry gained while Write was open, and only what was appended" do
    sign_in user
    opened = Digest::SHA256.hexdigest(entry.body_in_database.to_s).first(16)
    entry.update!(body: "Pancakes with #Leo<hr>From an email")

    patch entry_path(entry), params: {
      opened_version: opened,
      entry: { date: "November 10, 2026", entry: "Pancakes with #Leo<p>Snow by noon</p>", added: "<p>Snow by noon</p>" }
    }

    expect(response).to redirect_to(day_entry_path(year: 2026, month: 11, day: 10))
    expect(entry.reload.body).to eq("Pancakes with #Leo<hr>From an email<hr><p>Snow by noon</p>")
  end

  it "does not save the whole editor again when Write changed earlier words after the entry gained words" do
    sign_in user
    opened = Digest::SHA256.hexdigest(entry.body_in_database.to_s).first(16)
    entry.update!(body: "Pancakes with #Leo<hr>From an email")

    patch entry_path(entry), params: {
      opened_version: opened,
      entry: { date: "November 10, 2026", entry: "Late Pancakes with #Leo" }
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(entry.reload.body).to eq("Pancakes with #Leo<hr>From an email")
    expect(page).to have_css("form[data-writing=true]")
    expect(page).to have_field("entry[entry]", with: "Pancakes with #Leo<hr>From an email<hr>Late Pancakes with #Leo")
    expect(page.find("#error_explanation")).to have_content("your changes aren't saved yet")
    expect(page).to have_no_content("photo changes weren't kept")
    expect(page.find("input[name=opened_version]", visible: :all).value).not_to eq(opened)
  end

  it "says to redo a photo change when it shows both versions" do
    sign_in user
    patch entry_path(entry), params: { opened_version: "older", entry: { date: "November 10, 2026", entry: "Late", remove_image: "1" } }

    expect(page.find("#error_explanation")).to have_content("Your photo changes weren't kept")
  end
end
