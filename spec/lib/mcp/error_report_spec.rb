# frozen_string_literal: true

require "rails_helper"

RSpec.describe Mcp::ErrorReport do
  let(:user) { create(:user, plan: "PRO Monthly PayHere") }
  let(:server) { Mcp::DabbleServer.build_for_user(user) }

  before { allow(Sentry).to receive(:capture_exception) }

  def call_tool(name, arguments)
    JSON.parse(server.handle_json({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: name, arguments: arguments } }.to_json))
  end

  it "reports the method and tool of a failed call, and nothing that was sent" do
    failure = RuntimeError.new("boom")
    allow_any_instance_of(Mcp::EntrySearch).to receive(:search).and_raise(failure)

    expect(call_tool("search_entries", { query: "burnout" })).to have_key("error")
    expect(Sentry).to have_received(:capture_exception).with(failure, extra: { mcp_method: "tools/call", mcp_tool_name: "search_entries" })
  end

  it "answers a malformed date as an ordinary tool error" do
    { "search_entries" => { query: "burnout" }, "list_entries" => {}, "analyze_entries" => {} }.each do |tool, arguments|
      result = call_tool(tool, arguments.merge(start_date: "last week"))["result"]
      expect(result["isError"]).to be(true)
      expect(result.dig("content", 0, "text")).to include("Use YYYY-MM-DD")
    end
    expect(Sentry).not_to have_received(:capture_exception)
    expect(McpToolInvocation.where(success: false).count).to eq(3)
  end

  it "doesn't report a client's mistake" do
    expect(call_tool("no_such_tool", {})).to have_key("error")
    expect(Sentry).not_to have_received(:capture_exception)
  end

  it "keeps only names it knows" do
    expect(described_class.details(request: { method: "tools/call", params: { name: "private words" } }.to_json)).to eq(mcp_method: "tools/call")
    expect(described_class.details(request: { method: "private words" }.to_json)).to eq({})
    ["not json", "[]", nil, { method: "tools/call", params: "x" }.to_json].each do |request|
      expect(described_class.details(request: request).values).not_to include("x")
    end
    expect(described_class.details(nil)).to eq({})
  end
end
