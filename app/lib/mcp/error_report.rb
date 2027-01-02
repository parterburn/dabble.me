# frozen_string_literal: true

module Mcp
  # What Sentry hears about a failed MCP request: its method and tool, each only when it's one
  # of ours. The request itself holds journal text and search words, so it stays here.
  module ErrorReport
    module_function

    def deliver(exception, context)
      return if client_mistake?(exception)

      Sentry.capture_exception(exception, extra: details(context))
    end

    # An unknown tool or prompt, or malformed params. The client is told; the message can
    # repeat what it sent.
    def client_mistake?(exception)
      exception.is_a?(MCP::Server::RequestHandlerError) && exception.error_type != :internal_error
    end

    def details(context)
      message = parse(context.is_a?(Hash) ? context[:request] : nil)
      method = message["method"]
      params = message["params"]
      tool = params["name"] if method == MCP::Methods::TOOLS_CALL && params.is_a?(Hash)

      {
        mcp_method: (method if known_methods.include?(method)),
        mcp_tool_name: (tool if DabbleServer::TOOLS.any? { |known| known.name_value == tool })
      }.compact
    end

    def parse(request)
      message = request.is_a?(String) ? JSON.parse(request) : request
      message.is_a?(Hash) ? message.stringify_keys : {}
    rescue JSON::ParserError
      {}
    end

    def known_methods
      @known_methods ||= MCP::Methods.constants.map { |name| MCP::Methods.const_get(name) }.grep(String).freeze
    end
  end
end
