# frozen_string_literal: true

require "rails_helper"

# The signed-in navigation (NavigationHelper, shared/_navbar, shared/_section_nav).
RSpec.describe "Navigation", type: :request do
  include_context "has all objects"

  def doc
    Nokogiri::HTML(response.body)
  end

  def links(label)
    doc.css(%(nav[aria-label="#{label}"] a)).map { |link| link.text.squish }
  end

  # The places marked as the current one, once each: Write is in the page
  # twice, for phones and for computers.
  def current(label)
    doc.css(%(nav[aria-label="#{label}"] a[aria-current="page"])).map { |link| link.text.squish }.uniq
  end

  context "when signed in" do
    before { sign_in paid_user }

    it "marks the place each page belongs to" do
      paid_entry
      {
        today_path => "Today",
        entries_path => "Journal",
        group_entries_path("photos") => "Journal",
        spotify_path => "Journal",
        rewind_path(Date.current.year) => "Journal",
        entries_calendar_path => "Journal",
        day_entry_path(year: paid_entry.date.year, month: paid_entry.date.month, day: paid_entry.date.day) => "Journal",
        search_path => "Search",
        edit_user_registration_path => "Settings",
        security_path => "Settings",
        entry_templates_path => "Settings",
        import_path => "Settings",
        export_entries_path => "Settings"
      }.each do |path, place|
        get path

        expect(response).to have_http_status(:ok), path
        expect(current("Main")).to eq([place]), "#{path}: #{current('Main').inspect}"
      end
    end

    it "lists the views of the journal, and marks the one showing" do
      {
        entries_path => "Entries",
        group_entries_path(Date.current.year) => "Entries",
        group_entries_path("photos") => "Photos",
        spotify_path => "Songs",
        rewind_path(Date.current.year) => "Stats",
        entries_calendar_path => "Calendar"
      }.each do |path, view|
        get path

        # The tabs, for screens without room for shared/_journal_nav down the side.
        tabs = doc.css(".section-nav--journal a")
        expect(tabs.map(&:text)).to eq(%w[Entries Photos Songs Stats Calendar])
        expect(tabs.select { |tab| tab["aria-current"] == "page" }.map(&:text)).to eq([view]), path
      end
    end

    it "lists the pages under Settings, and marks the one showing" do
      {
        edit_user_registration_path => "Settings",
        entry_templates_path => "Templates",
        security_path => "Security",
        import_path => "Import",
        export_entries_path => "Export"
      }.each do |path, page|
        get path

        expect(links("Settings")).to eq(["Settings", "Templates", "Security", "Import", "Export", "Log out"])
        expect(current("Settings")).to eq([page]), "#{path}: #{current('Settings').inspect}"
      end
    end

    it "lists the admin pages under Settings for admins only" do
      get edit_user_registration_path
      expect(response.body).not_to include(admin_users_path)

      paid_user.update_columns(admin: true)
      get edit_user_registration_path
      admin = doc.css('nav[aria-labelledby="section-nav-admin"] a').map { |link| link.text.squish }
      expect(admin).to eq(["Closing", "Inspirations", "Notices", "OAuth apps", "Payments", "Stats", "Users"])
    end

    it "lets people pinch to zoom, and loads the site's fonts on every page" do
      [today_path, entries_path, new_entry_path, security_path].each do |path|
        get path

        expect(doc.at_css('meta[name="viewport"]')["content"]).not_to match(/maximum-scale|user-scalable/)
        expect(doc.at_css('link[rel="stylesheet"][href*="Instrument+Sans"]')).to be_present, path
      end
    end
  end

  it "marks Write on a Free account's page (PRO's has no navigation: entry_editor_spec)" do
    sign_in user
    get new_entry_path

    expect(current("Main")).to eq(["Write"])
  end

  it "offers Log in, and none of the journal's pages, to someone signed out" do
    get settings_path(token: paid_user.email_settings_token)

    expect(response).to have_http_status(:ok)
    expect(doc.at_css("header a[href='#{new_user_session_path}']").text).to eq("Log in")
    expect(doc.css('nav[aria-label="Main"], nav[aria-label="Settings"]')).to be_empty
  end
end
