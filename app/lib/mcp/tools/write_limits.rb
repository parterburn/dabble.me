# frozen_string_literal: true

module Mcp
  module Tools
    module WriteLimits
      module_function

      # Writes an assistant can make for one account, whatever token or client it uses: a cap on
      # what a looping or prompt-injected agent can do to a journal. Counted from the invocation
      # log (successful calls only), so a JSON-RPC batch or many tokens can't slip past it, and a
      # refused call doesn't push the window out. Reads are left to Rack::Attack's per-token limits.
      WRITE_LIMITS = {
        "create_entry" => [[30, 1.hour], [100, 1.day]],
        "get_image_upload_url" => [[30, 1.hour], [100, 1.day]]
      }.freeze

      WRITE_LOCK_NAMESPACE = 0x4d435057 # "MCPW": keeps these advisory locks apart from any others

      # A write tool's whole run, logged like any tool, while holding a per-account Postgres
      # advisory lock: the limit check, the write and its success row happen one call at a time
      # per account, so parallel calls (threads, workers, a batch) can't all pass a check at 29.
      def with_logged_write(tool_name, server_context, &)
        user_id = server_context && server_context[:user_id]
        return Helpers.with_logged_invocation(tool_name, server_context, &) if user_id.blank?

        lock_args = [WRITE_LOCK_NAMESPACE, Integer(user_id)]
        advisory_lock_sql("pg_advisory_lock", lock_args)
        Helpers.with_logged_invocation(tool_name, server_context, &)
      ensure
        advisory_lock_sql("pg_advisory_unlock", lock_args) if lock_args
      end

      def advisory_lock_sql(function, args)
        sql = ActiveRecord::Base.sanitize_sql_array(["SELECT #{function}(?, ?)", *args])
        ActiveRecord::Base.connection.select_value(sql)
      end

      def write_limit_response(user, tool_name, now: Time.current)
        WRITE_LIMITS.fetch(tool_name).each do |limit, period|
          recent = McpToolInvocation.successful.where(user_id: user.id, tool_name: tool_name, source: "oauth")
                                    .since(now - period).order(:created_at)
          next if recent.count < limit

          # The window frees a slot when the oldest call that still fills it ages out.
          oldest_counted = recent.offset(recent.count - limit).first&.created_at || now
          retry_in = [(oldest_counted + period - now).ceil, 60].max
          wait = retry_in < 2.hours ? "#{(retry_in / 60.0).ceil} minutes" : "#{(retry_in / 3600.0).ceil} hours"
          action = tool_name == "create_entry" ? "saved" : "asked for image uploads"
          text = "Rate limited: this account has #{action} #{limit} times through the Dabble Me connector " \
                 "in the last #{period.inspect}, the most it allows. Try again in #{wait}. " \
                 "Tell the user instead of retrying."
          return MCP::Tool::Response.new([{ type: "text", text: text }], error: true)
        end
        nil
      end
    end
  end
end
