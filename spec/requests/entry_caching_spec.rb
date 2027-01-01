# frozen_string_literal: true

require "rails_helper"

# Rails.cache is Redis in production, and journals must not reach Redis (THREAT_MODEL.md).
RSpec.describe "Caching on the journal's pages", type: :request do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:store) { ActiveSupport::Cache::MemoryStore.new }

  around do |example|
    caching = ActionController::Base.perform_caching
    cache_store = ActionController::Base.cache_store
    ActionController::Base.perform_caching = true
    ActionController::Base.cache_store = store
    example.run
  ensure
    ActionController::Base.perform_caching = caching
    ActionController::Base.cache_store = cache_store
  end

  it "keeps no part of an entry" do
    entry = FactoryBot.create(:entry, user: user, date: 3.days.ago, body: "<p>Only for me</p>")
    sign_in user
    day = { year: entry.date.year, month: entry.date.month, day: entry.date.day }

    [entries_path, day_entry_path(day), search_path(search: { term: "only" }), entries_calendar_path(day: entry.date.to_date.strftime("%Y-%m"))].each do |path|
      get path
      expect(response.body).to include("nly for me").or(include("Only</mark> for me")), path
    end
    expect(store.instance_variable_get(:@data).keys).to be_empty
  end
end
