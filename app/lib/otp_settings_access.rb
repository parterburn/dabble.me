# frozen_string_literal: true

# Whether this browser may open the two-factor settings now. It stands in for devise-otp's own
# check (OtpSettingsGate, OtpSettingsRefresh).
#
# With two-factor on, it takes an authenticator or recovery code entered in this browser in the
# last FreshSignIn::FRESH_FOR: at sign-in, when turning it on, or on the "Confirm it's you" page.
# A password, an emailed code, a trusted browser or a passkey isn't enough for that.
# With it off, a recent sign-in (FreshSignIn) or a recent confirmation will do.
module OtpSettingsAccess
  CONFIRMED_KEY = "otp_settings_confirmed_at"
  SECOND_FACTOR_KEY = "otp_second_factor_at"
  # How long recovery codes can be seen after two-factor is turned on.
  RECOVERY_CODES_FOR = 10.minutes

  module_function

  def allowed?(user, session)
    return recent?(session[SECOND_FACTOR_KEY]) if user.otp_enabled?

    FreshSignIn.fresh?(session) || recent?(session[CONFIRMED_KEY])
  end

  def confirm(session)
    session[CONFIRMED_KEY] = Time.current.to_i
  end

  def confirm_second_factor(session)
    confirm(session)
    session[SECOND_FACTOR_KEY] = Time.current.to_i
  end

  def forget_second_factor(session)
    session.delete(SECOND_FACTOR_KEY)
  end

  def recovery_codes_shown?(user)
    user.otp_enabled? && user.otp_enabled_on.present? && user.otp_enabled_on > RECOVERY_CODES_FOR.ago
  end

  def recent?(stamp)
    stamp.is_a?(Integer) && Time.zone.at(stamp) > FreshSignIn::FRESH_FOR.ago
  end
end
