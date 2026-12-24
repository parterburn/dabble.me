# frozen_string_literal: true

module Mcp
  module Tools
    class ListEntries < MCP::Tool
      meta Helpers::OAUTH_REQUIRED_META

      tool_name 'list_entries'
      title 'List journal entries'
      description 'Read the signed-in user’s private Dabble Me journal entries newest first, optionally within an inclusive date range. Use when the user asks to review a period such as last week or last month without requiring a keyword. An entry with a photo includes image_url, a direct https link to the image that can expire within the hour. An entry with Spotify songs appends each one on its own line after the excerpt, as “🎶 [Artist - Title](https://open.spotify.com/track/…)”. Dated tags are appended at the end, one per line, as “#Leo (9 years, 2 days)”.'
      annotations(
        title: 'List journal entries',
        read_only_hint: true,
        destructive_hint: false,
        idempotent_hint: true,
        open_world_hint: false
      )
      input_schema(
        type: 'object',
        properties: {
          start_date: { type: 'string', description: 'Optional YYYY-MM-DD inclusive start date.' },
          end_date: { type: 'string', description: 'Optional YYYY-MM-DD inclusive end date.' },
          limit: {
            type: 'integer',
            minimum: 1,
            maximum: Mcp::EntrySearch::MAX_LIMIT,
            description: "Maximum entries to return (1–#{Mcp::EntrySearch::MAX_LIMIT}; default 50). total_entries reports the full count in the date range."
          }
        },
        additionalProperties: false
      )

      def self.call(server_context:, start_date: nil, end_date: nil, limit: nil)
        Helpers.with_logged_invocation('list_entries', server_context) do
          user = Helpers.scoped_user!(server_context)
          denied = Helpers.journal_access_response(user)
          next denied if denied

          result = Mcp::EntrySearch.new(user: user).list(
            limit: limit || Mcp::EntrySearch::MAX_LIMIT,
            since: start_date,
            until_date: end_date
          )

          data = {
            content_notice: Helpers::ENTRY_TEXT_NOTICE,
            total_entries: result[:total_matches],
            entries: result[:entries].map { |e| Helpers.normalize_entry_row(e) }
          }

          MCP::Tool::Response.new(
            [{ type: 'text', text: JSON.pretty_generate(data) }],
            structured_content: data
          )
        end
      end
    end
  end
end
