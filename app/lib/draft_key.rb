# frozen_string_literal: true

# The key that locks a writer's unsaved writing in their browser (drafts.js). Only their signed-in
# pages carry it, so a draft left on a computer after they've signed out, or been signed out from
# another device, takes signing in again (or a page the browser still has cached) to read. It's worked
# out from the app's secret each time, and never stored.
module DraftKey
  def self.for(user)
    secret = Rails.application.key_generator.generate_key("unsaved writing in the browser", 32)
    Base64.strict_encode64(OpenSSL::HMAC.digest("SHA256", secret, user.id.to_s))
  end
end
