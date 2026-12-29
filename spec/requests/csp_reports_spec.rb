# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Reports of what the content security policy would block", type: :request do
  let(:events) { [] }
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }

  before do
    allow(Rails).to receive(:cache).and_return(cache)
    Sentry.init do |config|
      config.dsn = "https://key@sentry.example/1"
      config.background_worker_threads = 0
      config.send_client_reports = false
      config.breadcrumbs_logger = []
      config.before_send = lambda do |event, _hint|
        events << event
        nil
      end
    end
  end

  after { Sentry.close }

  def report(fields, type: "application/csp-report")
    body = { "csp-report" => {
      "document-uri" => "http://www.example.com/search?search[term]=private+words",
      "referrer" => "http://www.example.com/settings?token=secret-token",
      "effective-directive" => "script-src-elem",
      "blocked-uri" => "https://bad.example/path?word=private",
      "source-file" => "http://www.example.com/entries/2026/12/29?token=secret-token",
      "line-number" => 12,
      "script-sample" => "private words"
    }.merge(fields) }
    post "/csp_reports", params: body.to_json, headers: {
      "CONTENT_TYPE" => type, "Referer" => "http://www.example.com/search?search[term]=private+words"
    }
  end

  it "sends Sentry the directive, the blocked site and the route, and nothing private" do
    report({})

    expect(response).to have_http_status(:no_content)
    expect(events.size).to eq(1)
    expect(events.first.message).to eq("Content security policy: script-src-elem would block https://bad.example")
    expect(events.first.extra).to include(page: "searches#show", source: "the page:12")
    # The stack trace quotes this file, so leave it out of the search.
    sent = events.first.to_h.except(:threads, :modules)
    expect(sent.to_json).not_to match(%r{private|secret-token|2026/12/29})
    expect(sent[:request]).to be_blank
  end

  it "names our own script" do
    report({ "source-file" => "http://www.example.com/assets/application-abc123.js", "blocked-uri" => "eval" })

    expect(events.first.extra).to include(source: "/assets/application-abc123.js:12", blocked: "eval")
  end

  it "ignores an inline script that names no file, and keeps one from our page" do
    report({ "blocked-uri" => "inline", "source-file" => nil })
    report({ "blocked-uri" => "inline", "source-file" => "" })
    expect(events).to be_empty

    report({ "blocked-uri" => "inline" })
    expect(events.first.extra).to include(source: "the page:12", blocked: "inline")
  end

  it "ignores browser extensions, other sites' pages, unknown directives and anything that isn't a report" do
    report({ "blocked-uri" => "chrome-extension://abcdef/x.js" })
    report({ "source-file" => "moz-extension://abcdef/x.js", "blocked-uri" => "inline" })
    report({ "blocked-uri" => "chrome-extension" })
    report({ "source-file" => "moz-extension", "blocked-uri" => "inline" })
    report({ "document-uri" => "https://elsewhere.example/" })
    report({ "document-uri" => "mailto:x" })
    report({ "effective-directive" => "private words" })
    report({}, type: "text/plain")
    ["", "[]", "null", "{", '{"csp-report":"x"}', "\xFF", "x" * 20_000].each do |body|
      post "/csp_reports", params: body, headers: { "CONTENT_TYPE" => "application/csp-report" }
      expect(response).to have_http_status(:no_content)
    end

    expect(events).to be_empty
  end

  it "keeps odd addresses out of the report" do
    report({ "blocked-uri" => "private words", "source-file" => nil })
    report({ "blocked-uri" => "myapp:private", "document-uri" => "http://www.example.com/no/such/private/page" })

    expect(events.map { |event| event.extra[:blocked] }).to all(eq("other"))
    expect(events.last.extra[:page]).not_to include("private")
  end

  it "takes made-up values without an error, which would be sent to Sentry with the request" do
    [{}, [1], true, nil, "x", "9" * 400].each { |line| report({ "line-number" => line }) }
    ["mailto:x", { "a" => 1 }, "http://[", "\u0000"].each { |address| report({ "blocked-uri" => address, "source-file" => address }) }
    [%("line-number":1e999), %("blocked-uri":"a\xFFb"), '"blocked-uri":"\udc00"', '"effective-directive":"\udc00"'].each do |field|
      body = %({"csp-report":{"document-uri":"http://www.example.com/","effective-directive":"img-src","source-file":"http://www.example.com/",#{field}}})
      post "/csp_reports", params: body.b, headers: { "CONTENT_TYPE" => "application/csp-report" }
      expect(response).to have_http_status(:no_content)
    end

    expect(events.map(&:message)).to all(start_with("Content security policy: "))
  end

  it "stops at the daily limits, for one problem and for all of them" do
    5.times { report({}) }
    expect(events.size).to eq(CspReport::PER_PROBLEM)

    stub_const("CspReport::PER_DAY", 5)
    6.times { |i| report({ "blocked-uri" => "https://site#{i}.example" }) }
    expect(events.size).to eq(5)
    expect(events.map { |event| event.tags[:csp_daily_limit_reached] }).to eq([false, false, false, false, true])
    expect(cache).not_to receive(:increment)
    report({ "blocked-uri" => "https://one-more.example" })
  end

  it "sends nothing when the counts can't be kept" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::NullStore.new)
    allow(Rails.cache).to receive(:increment).and_return(nil)
    report({})

    expect(events).to be_empty
  end
end
