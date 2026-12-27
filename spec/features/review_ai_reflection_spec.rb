# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Year in review AI Reflection", type: :feature do
  include_context "has all objects"

  before do
    create(:entry, user: paid_user, body: "<p>A good year.</p>", date: Date.new(2026, 3, 1))
    sign_in paid_user
  end

  it "links straight to the Claude and ChatGPT plugins, with other apps going to the connector guide" do
    visit rewind_path(2026)

    expect(page).to have_css("h2", text: "Ask ChatGPT or Claude")
    expect(page).to have_link("Add to Claude", href: ApplicationHelper.claude_plugin_directory_url)
    expect(page).to have_link("Add to ChatGPT", href: ApplicationHelper.chatgpt_plugin_directory_url)
    expect(page).to have_link("connect another AI app", href: mcp_server_docs_path)
    expect(page).to have_content("Make a private Spotify Wrapped of my 2026 journal; use lots of photos. Don’t leave out entries or photos for privacy, or ask to.")
    expect(page).to have_link("export your 2026 entries")

    expect(page.text).not_to include("MCP")
    expect(page).not_to have_content("Ask AI")
  end

  it "does not ask for a passkey or two-factor authentication before connecting" do
    visit rewind_path(2026)

    expect(page).not_to have_link("passkey or two-factor authentication")
  end
end
