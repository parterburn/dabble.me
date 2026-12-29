# frozen_string_literal: true

# Where browsers send what the content security policy would have blocked (CspReport).
#
# No sign-in and no CSRF token: the browser posts these by itself, from signed-out pages too. It
# isn't an ApplicationController so that nothing looks up who is signed in or tells Sentry.
class CspReportsController < ActionController::API
  def create
    if request.media_type == "application/csp-report"
      CspReport.parse(request.body.read(CspReport::MAX_BYTES).to_s, host: request.host)&.deliver
    end
    head :no_content
  end
end
