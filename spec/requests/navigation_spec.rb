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

  # The pages under Journal or Settings: tabs, and down the side of a window with room for it.
  def tabs
    doc.css(".section-nav[aria-label] a")
  end

  def side_links
    doc.css("nav.s-side-nav a")
  end

  def marked(links)
    links.select { |link| link["aria-current"] == "page" }.map { |link| link.text.squish }
  end

  def current(label)
    doc.css(%(nav[aria-label="#{label}"] a[aria-current="page"])).map { |link| link.text.squish }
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

        expect(tabs.map(&:text)).to eq(%w[Entries Calendar Photos Songs Stats])
        expect(marked(tabs)).to eq([view]), path
      end
    end

    # A day's entry can carry a time (the last day of a year or month used to be cut off at midnight).
    it "finds an entry from late on December 31 in its year, its month and its Stats" do
      Entry.where(user: paid_user).delete_all
      create(:entry, user: paid_user, date: Time.zone.local(2025, 12, 31, 18))

      [group_entries_path(2025), group_entries_path(2025, 12), rewind_path(2025)].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
        expect(flash[:alert]).to be_nil, path
      end
    end

    it "opens every year's Stats, or the only year's" do
      Entry.where(user: paid_user).delete_all
      stats = -> { [tabs, side_links].map { |links| links.find { |link| link.text.squish.start_with?("Stats") }&.[]("href") }.compact.uniq }

      create(:entry, user: paid_user, date: Date.new(2025, 6, 1))
      get entries_path
      expect(stats.call).to eq([rewind_path(2025)])

      create(:entry, user: paid_user, date: Date.new(2026, 6, 1))
      get entries_path
      expect(stats.call).to eq([rewind_path("all")])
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

        expect(tabs.map(&:text)).to eq(["Settings", "Templates", "Security", "Import", "Export", "Support", "Log out"])
        expect(tabs[-2]["href"]).to eq(support_path)
        expect(marked(tabs)).to eq([page]), path
        expect(marked(side_links)).to eq([page]), path
      end
    end

    it "counts the templates down the side, on PRO" do
      [paid_user, user].each do |someone|
        someone.update!(app_settings_hash: EntryTemplates.store({}, Array.new(2) { |i| { "id" => "t#{i}", "name" => "T", "runs" => [], "library" => nil } }))
        sign_in someone
        get edit_user_registration_path
        expect(side_links.map { |link| link.text.squish }).to include(someone == paid_user ? "Templates 2" : "Templates")
      end
    end

    it "lists the parts of the Settings page down the side, all of them on the page" do
      FactoryBot.create(:entry, user: paid_user, date: 2.years.ago) # something for the filters to go by
      [paid_user, user].each do |someone|
        sign_in someone
        get edit_user_registration_path

        parts = side_links.select { |link| link["href"].start_with?("#") }
        expect(parts.map(&:text)).to eq(["Plan", "Email", ("Entry filters" if someone == paid_user), ("Tag dates" if someone == paid_user), "Profile"].compact)
        expect(parts.map { |link| doc.css(link["href"]).size }).to all(eq(1))
      end

      here = side_links.map(&:text)

      get entry_templates_path
      expect(side_links.map(&:text)).to eq(here)
      expect(side_links.map { |link| link["href"] }).to include("#{edit_user_registration_path}#profile")

      get posting_address_path
      expect(marked(side_links)).to eq(["Email"])
      expect(marked(tabs)).to eq(["Settings"])
    end

    it "lists the admin pages under Settings for admins only" do
      get edit_user_registration_path
      expect(response.body).not_to include(admin_users_path)

      paid_user.update_columns(admin: true)
      get edit_user_registration_path
      admin = doc.css('nav[aria-labelledby="section-nav-admin"] a').map { |link| link.text.squish }
      expect(admin).to eq(["Closing", "Inspirations", "Notices", "OAuth apps", "Payments", "Stats", "Users"])
      expect(side_links.map(&:text).last(7)).to eq(admin)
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

    expect(doc.at_css("header a[href='#{new_entry_path}']")["aria-current"]).to eq("page")
    expect(current("Main")).to be_empty
  end

  it "offers Log in, and none of the journal's pages, to someone signed out" do
    get settings_path(token: paid_user.email_settings_token)

    expect(response).to have_http_status(:ok)
    expect(doc.at_css("header a[href='#{new_user_session_path}']").text).to eq("Log in")
    expect(doc.css('nav[aria-label="Main"], nav[aria-label="Settings"]')).to be_empty
  end
end
