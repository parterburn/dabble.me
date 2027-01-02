# frozen_string_literal: true

require "rails_helper"
require "sentry/rails/controller_transaction"
require "sentry/rails/breadcrumb/active_support_logger"
require "sentry/rails/tracing"
require Rails.root.join("lib/sentry_sensitive_scrubber")

# Sends marked text through the endpoints that take it, with Sentry wired up as in production
# (tracing on), and checks that none of it would leave.
RSpec.describe "What reaches Sentry", type: :request do
  let(:marker) { "zanzibarquokka" }
  let(:user) { create(:user, plan: "PRO Monthly PayHere") }
  let!(:entry) { create(:entry, user: user, body: "A quiet day", date: 3.days.ago) }
  let(:events) { [] }

  before(:all) do
    [ActionController::Base, ActionController::API].each do |base|
      base.include(Sentry::Rails::ControllerTransaction) unless base < Sentry::Rails::ControllerTransaction
    end
  end

  before do
    keep = lambda do |event, _hint|
      SentrySensitiveScrubber.scrub_event!(event)
      events << event.to_json_compatible.except("modules", "threads", "sdk")
      nil
    end
    Sentry.init do |config|
      config.dsn = "https://key@sentry.example/1"
      config.background_worker_threads = 0
      config.send_client_reports = false
      config.breadcrumbs_logger = [:active_support_logger]
      config.traces_sample_rate = 1.0
      config.before_send = keep
      config.before_send_transaction = keep
    end
    Sentry::Rails::Breadcrumb::ActiveSupportLogger.inject(Sentry.configuration.rails.active_support_logger_subscription_items)
    Sentry::Rails::Tracing.register_subscribers(Sentry.configuration.rails.tracing_subscribers)
    Sentry::Rails::Tracing.subscribe_tracing_events
    Sentry::Rails::Tracing.patch_active_support_notifications
    @probe = ActiveSupport::Notifications.subscribe("process_action.action_controller") { Sentry.capture_message("probe") }
  end

  after do
    ActiveSupport::Notifications.unsubscribe(@probe)
    Sentry::Rails::Breadcrumb::ActiveSupportLogger.detach
    Sentry::Rails::Tracing.unsubscribe_tracing_events
    Sentry::Rails::Tracing.remove_active_support_notifications_patch
    Sentry.close
  end

  def token(application, scopes)
    { "Authorization" => "Bearer #{Doorkeeper::AccessToken.create!(application: application, resource_owner_id: user.id, scopes: scopes).plaintext_token}" }
  end

  def expect_nothing_private
    expect(events.map { |event| event["type"] }).to include("event", "transaction")
    expect(events.flat_map { |event| event["spans"] || [] }.map { |span| span["op"] }).to include("view.process_action.action_controller")
    expect(events.flat_map { |event| event.dig("breadcrumbs", "values") || [] }.map { |crumb| crumb["category"] }).to include("start_processing.action_controller")
    expect(events.to_json.scan(/.{0,80}#{marker}/i)).to be_empty
  end

  it "keeps what the iPhone app sends" do
    headers = token(MobileApp.ensure_application!, MobileApp::SCOPE)
    document = [{ type: "paragraph", runs: [{ text: marker }] }]

    post "/api/v1/entries", params: { date: "2026-01-04", document: document, something_new: marker }, headers: headers, as: :json
    expect(response).to be_successful
    patch "/api/v1/entries/#{entry.id}", params: { document: document }, headers: headers, as: :json
    expect(response).to be_successful
    get "/api/v1/search", params: { q: marker }, headers: headers
    get "/api/v1/search", params: { all: [marker, "day"] }, headers: headers
    expect(response).to be_successful
    post "/api/v1/dated_hashtags", params: { tag: marker, date: "2019-02-03" }, headers: headers, as: :json
    patch "/api/v1/app_settings", params: { entry_template: [{ text: marker }] }, headers: headers, as: :json
    post "/api/v1/song_matches", params: { tracks: [{ artist: marker, title: marker }] }, headers: headers, as: :json

    expect_nothing_private
  end

  it "keeps what the website sends" do
    user.allow_browser_ai!(true)
    sign_in user

    post "/entries", params: { entry: { date: "2026-01-04", entry: marker } }
    patch "/entries/#{entry.id}", params: { entry: { date: entry.date.to_date.iso8601, entry: marker } }
    post "/today", params: { body: marker }
    get "/search", params: { search: { term: marker } }
    get "/entries/#{entry.date.year}/#{entry.date.month}/#{entry.date.day}", params: { return_to: "/search?search%5Bterm%5D=#{marker}" }
    post "/entries/export", params: { search: { term: marker } }
    allow(ImportUploadStore).to receive(:store_text!).and_return("exports/imports/x.txt")
    put "/entries/import/text", params: { entry: "2014-10-02\n\n#{marker}" }
    post "/settings/templates", params: { template_name: marker, body: marker }
    put "/users", params: { user: { past_filter: marker, first_name: marker } }
    post "/webmcp/journal/search", params: { query: marker }, as: :json
    expect(response).to be_successful
    get "/today", params: { something_new: marker }, headers: { "Referer" => "http://www.example.com/gift/#{marker}" }

    expect_nothing_private
  end

  it "keeps what MCP clients send, even when a tool fails" do
    app = Doorkeeper::Application.create!(name: "Claude", redirect_uri: "https://claude.ai/callback", confidential: false, scopes: "mcp:access")
    headers = token(app, "mcp:access")
    call = lambda do |name, arguments|
      post "/mcp", params: { jsonrpc: "2.0", id: marker, method: "tools/call", params: { name: name, arguments: arguments } }, headers: headers, as: :json
    end

    call.call("search_entries", { query: marker })
    expect(response).to be_successful
    call.call("create_entry", { body: marker, image_base64: marker })
    allow_any_instance_of(Mcp::EntrySearch).to receive(:search).and_raise("boom")
    call.call("search_entries", { query: marker })

    expect(events.filter_map { |event| event["extra"] }).to include("mcp_method" => "tools/call", "mcp_tool_name" => "search_entries")
    expect_nothing_private
  end

  it "keeps inbound email, tokens and codes in addresses" do
    post "/email_processor", params: { recipient: "#{marker}@example.com", from: "#{marker}@example.org", subject: marker, "stripped-text" => marker }
    get "/users/password/edit", params: { reset_password_token: marker }
    get "/settings", params: { token: marker }, headers: { "Referer" => "http://www.example.com/settings?token=#{marker}" }
    get "/settings/#{marker}"
    get "/gift/#{marker}"
    get "/exports/#{marker}"

    expect_nothing_private
  end

  it "keeps job arguments" do
    job = { "class" => "ActiveJob::QueueAdapters::SidekiqAdapter::JobWrapper", "jid" => "abc123", "args" => [{ "arguments" => [marker] }] }
    Sentry::Sidekiq::ErrorHandler.new.call(RuntimeError.new("delivery failed"), { context: "Job raised exception", job: job, jobstr: job.to_json })
    Sentry.capture_exception(RuntimeError.new("job failed"), extra: { active_job: "SomeJob", arguments: [marker] })

    expect(events.first.dig("contexts", "sidekiq")).to include("jid" => "abc123")
    expect(events.last["extra"]).to eq("active_job" => "SomeJob")
    expect(events.to_json).not_to include(marker)
  end
end
