# Per-request state, reset by Rails between requests.
class Current < ActiveSupport::CurrentAttributes
  # The device making this request (UserSession), set by WebSessions or Api::V1::BaseController.
  attribute :user_session
  # The phone's own time zone on an iOS app request (X-Time-Zone), set by Api::V1::BaseController.
  # "Today" in the app follows the phone, so a trip doesn't show yesterday's or tomorrow's date.
  # Nil elsewhere (web, MCP, email, jobs): those use the account's Email-tab zone.
  attribute :time_zone
end
