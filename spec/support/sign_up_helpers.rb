# frozen_string_literal: true

# Makes an account on the web the way people do: an email, then the code sent to it.
module SignUpHelpers
  def sign_up_with_code(email, gift_code: nil)
    post email_codes_path, params: { intent: "sign_up", user: { email: email }, gift_code: gift_code }.compact
    post verify_email_code_path, params: { code: EmailCode.issue!(email, purpose: EmailSignIn::PURPOSE) }
  end

  # The same in the app, which signs in with the answer.
  def app_sign_up_with_code(email, **params)
    code = EmailCode.issue!(email, purpose: EmailSignIn::PURPOSE)
    post "/api/v1/session/code/verify", params: { email: email, code: code, **params }, as: :json
  end
end

RSpec.configure { |config| config.include SignUpHelpers, type: :request }
