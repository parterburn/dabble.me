# frozen_string_literal: true

MCP.configure do |config|
  config.exception_reporter = lambda do |exception, server_context|
    Mcp::ErrorReport.deliver(exception, server_context)
  end
end
