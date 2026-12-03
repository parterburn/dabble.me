# frozen_string_literal: true

module Mcp
  module Tools
    class GetImageUploadUrl < MCP::Tool
      meta Helpers::OAUTH_REQUIRED_META

      tool_name 'get_image_upload_url'
      title 'Prepare a journal image upload'
      description 'Prepare one image for a new Dabble Me journal entry when your AI app does not host it on its own file service. Returns a short-lived presigned PUT URL, required headers, and an uploaded_image_key. PUT the user-provided bytes to that URL, then pass the key to create_entry. If your AI app already hosts the image on its own file service (such as a ChatGPT file link), skip this tool and pass image_url to create_entry instead; create_entry refuses image_url links on other sites. Prefer this flow over base64 for local images.'
      annotations(
        title: 'Prepare a journal image upload',
        read_only_hint: false,
        destructive_hint: false,
        idempotent_hint: false,
        open_world_hint: false
      )
      input_schema(
        type: 'object',
        properties: {
          filename: {
            type: 'string',
            description: 'Original image filename, used only to choose a safe extension. Example: photo.jpg.'
          },
          content_type: {
            type: 'string',
            description: 'Image MIME type for the upload, e.g. image/jpeg, image/png, image/webp, image/heic.'
          }
        },
        required: ['content_type'],
        additionalProperties: false
      )

      def self.call(server_context:, filename: nil, content_type: nil)
        WriteLimits.with_logged_write('get_image_upload_url', server_context) do
          user = Helpers.scoped_user!(server_context)
          denied = Helpers.journal_access_response(user) || WriteLimits.write_limit_response(user, 'get_image_upload_url')
          next denied if denied

          data = Mcp::PresignedImageUpload.new(user: user).call(
            filename: filename,
            content_type: content_type
          )

          MCP::Tool::Response.new(
            [{ type: 'text', text: JSON.pretty_generate(data) }],
            structured_content: data
          )
        end
      end
    end
  end
end
