# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Browser AI assistants setting", type: :request do
  include_context "has all objects"

  let(:json) { { "CONTENT_TYPE" => "application/json" } }

  def call_tool(action)
    post "/webmcp/journal/#{action}", params: { query: "hello" }.to_json, headers: json
  end

  def setting
    get security_path
    Nokogiri::HTML(response.body).at_css("#browser-ai")
  end

  it "is off until the writer turns it on" do
    sign_in paid_user

    %w[session search list analyze].each do |action|
      call_tool(action)
      expect(response).to have_http_status(:forbidden)
      expect(JSON.parse(response.body)).to include("isError" => true)
      expect(JSON.parse(response.body)).not_to have_key("data")
    end
    get "/webmcp/journal/session"
    expect(response).to have_http_status(:forbidden)
    expect(McpToolInvocation.count).to eq(0)

    ["/entries/new?day=#{40.days.ago.to_date.iso8601}", edit_entry_path(paid_entry), "/search"].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("toolname=", "toolparamdescription=", "list_journal_entries")
    end
  end

  it "turns on and off from Account security, keeping other settings" do
    paid_user.agree_to_reflections!
    sign_in paid_user

    expect(setting.text).to include("Off")
    expect(setting.ancestors("form")).to be_empty
    expect(setting.at_css("form")["action"]).to eq(browser_ai_setting_path)

    post browser_ai_setting_path
    expect(response).to redirect_to(security_path(anchor: "connected-apps"))
    expect(setting.text).to include("On", "Turn off")
    call_tool("list")
    expect(response).to have_http_status(:ok)
    get "/search"
    expect(response.body).to include('toolname="search_journal"', "list_journal_entries")

    delete browser_ai_setting_path
    expect(response).to redirect_to(security_path(anchor: "connected-apps"))
    expect(setting.text).to include("Off", "Turn on")
    call_tool("list")
    expect(response).to have_http_status(:forbidden)
    expect(paid_user.reload).to be_agreed_to_reflections
  end

  it "is offered on free accounts too" do
    sign_in user
    expect(setting.text).to include("Turn on")
    expect(setting.text).not_to include("summarize")
  end

  it "needs a sign-in" do
    post browser_ai_setting_path
    expect(response).to redirect_to(new_user_session_path)
  end
end
