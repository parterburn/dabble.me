# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Content security policy", type: :request do
  def policy = response.headers.fetch("Content-Security-Policy-Report-Only")

  def directive(name)
    policy.split("; ").find { |part| part.start_with?("#{name} ") }
  end

  it "only reports, and names each inline script on the page" do
    get "/support"

    expect(response.headers).not_to have_key("Content-Security-Policy")
    expect(directive("report-uri")).to eq("report-uri /csp_reports")
    nonce = directive("script-src")[/'nonce-([^']+)'/, 1]
    inline = Nokogiri::HTML(response.body).css("script:not([src])").reject { |script| script["type"].to_s.include?("json") }
    expect(inline).to be_present
    expect(inline.pluck("nonce")).to all(eq(nonce))
    expect(directive("style-src")).to include("'unsafe-inline'")
    expect(directive("style-src")).not_to include("nonce-")
  end

  it "covers full-size photos" do
    get "/support"

    expect(directive("img-src")).to include("https://#{Entry::CDN_HOST}")
  end

  it "leaves form redirects alone on the pages that can lead to a connected app" do
    get "/users/sign_in"
    expect(directive("form-action")).to be_nil

    get "/subscribe"
    expect(directive("form-action")).to include("https://checkout.stripe.com")
  end

  it "lets an export that's ready come from storage" do
    sign_in create(:user)
    get "/entries/export"

    expect(directive("form-action")).to include("'self'", "https://*.amazonaws.com")
  end

  it "adds Google's charts to Admin Stats, and only there" do
    allow(AdminAccess).to receive(:passkey_required?).and_return(false)
    sign_in create(:user, admin: true)

    get "/admin/stats"
    expect(directive("script-src")).to include("'self'", "https://www.gstatic.com", "'nonce-")
    expect(directive("style-src")).to include("'self'", "'unsafe-inline'", "https://www.gstatic.com")

    get "/admin/users"
    expect(policy).not_to include("www.gstatic.com")
  end

  it "has a nonce on every inline script, and no inline event handlers, in the views" do
    views = Rails.root.glob("app/views/**/*.html.erb")
    tags = views.flat_map { |view| view.read.scan(/<script\b(?:<%.*?%>|[^>])*>/mi).map { |tag| "#{view.basename}: #{tag}" } }
    expect(tags.grep_v(/nonce=|src=|json/)).to be_empty

    handlers = views.select { |view| view.read.match?(/\s(?:on(?:click|change|submit|load|error|input|key\w+)=|onclick:)/) }
    expect(handlers).to be_empty
  end
end
