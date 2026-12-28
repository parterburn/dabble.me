# frozen_string_literal: true

# Signing keys, and what an Android browser hands over when notifications are turned on.
module PushReminderHelpers
  ANDROID = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Mobile Safari/537.36"

  def with_vapid_keys
    key = WebPush.generate_key
    stub_const("ENV", ENV.to_h.merge("VAPID_PUBLIC_KEY" => key.public_key, "VAPID_PRIVATE_KEY" => key.private_key))
  end

  def push_details(path: "one", host: "fcm.googleapis.com")
    {
      endpoint: "https://#{host}/fcm/send/#{path}",
      p256dh_key: Base64.urlsafe_encode64(OpenSSL::PKey::EC.generate("prime256v1").public_key.to_octet_string(:uncompressed), padding: false),
      auth_key: Base64.urlsafe_encode64(SecureRandom.bytes(16), padding: false),
      hour: 20
    }
  end
end

RSpec.configure { |config| config.include PushReminderHelpers }
