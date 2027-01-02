# frozen_string_literal: true

# Passwordless sign-in and sign-up, on the web (EmailCodesController) and in the app
# (Api::V1::EmailCodesController): type an email, get a six-digit code (EmailCode), enter it.
#
# Sending answers the same whether or not the address has an account, so the form never says
# which emails are on Dabble Me. The email itself differs ("sign in" or "create your account"),
# since only the inbox's owner reads it. An address with no account gets one only once its code
# is entered, so a mistyped address leaves nothing behind, and entering the code confirms the
# address (users.email_verified_at).
#
# Accounts with a password keep it: the code is another way in, not a replacement. An account
# with 2FA still needs its authenticator code after the emailed one.
module EmailSignIn
  PURPOSE = 'sign_in'

  Completed = Struct.new(:user, :created, keyword_init: true)

  # Accounts made from here on by password (the old sign-up forms, now gone, didn't check the
  # address) count as unclaimed until an emailed code proves the inbox. Older accounts are left
  # alone: they predate users.email_verified_at.
  UNCLAIMED_FROM = Time.utc(2026, 11, 23)

  module_function

  def normalize(email)
    EmailCode.normalize(email)
  end

  def valid_address?(email)
    email = normalize(email)
    email.match?(User::VALID_EMAIL_REGEX) && !User.blocked_email_domain?(email.split('@', 2).last)
  end

  # :sent, :invalid_email, :too_soon or :too_many.
  def send_code(email)
    email = normalize(email)
    return :invalid_email unless valid_address?(email)

    status = EmailCode.send_status(email, purpose: PURPOSE)
    return status unless status == :ok

    code = EmailCode.issue!(email, purpose: PURPOSE)
    UserMailer.sign_in_code(email, code, new_account: account_for(email).nil?).deliver_later
    :sent
  end

  # The account at this address, if there is one.
  def account_for(email)
    User.find_for_authentication(email: normalize(email))
  end

  # An account someone made with this address by password, or moved onto it without a code to
  # the new inbox (Account Security asks for one, so only other paths, like an admin edit, do
  # this), before its owner ever proved they read the inbox. Whoever made it may not own the
  # address, so the first code sign-in wipes its credentials
  # (User#clear_credentials_for_email_claim!).
  #
  # Never one with 2FA on: its authenticator code is always asked for, and nothing is wiped.
  # An account has to prove its address before it can turn 2FA on (SessionsController#validate_otp).
  def unclaimed?(user)
    unproven?(user) && !user.otp_enabled?
  end

  # Nobody has shown yet that they read this account's inbox.
  #
  # Never an admin's: admins are made in the Rails console, and their passkeys and 2FA stay
  # (AdminAccounts), so a code sign-in to one still needs its 2FA code and wipes nothing.
  def unproven?(user)
    return false if AdminAccounts.protected?(user)

    user.email_verified_at.nil? && (user.created_at >= UNCLAIMED_FROM || user.email_changed_at.present?)
  end

  # Made before UNCLAIMED_FROM, so nothing recorded says who added its passkeys: every password
  # reset removes them (User#reset_password). As with #unclaimed?, never an admin's or those of
  # an account with 2FA on.
  def passkeys_unvouched?(user)
    !AdminAccounts.protected?(user) && user.created_at < UNCLAIMED_FROM && !user.otp_enabled?
  end

  # A signed-in account proves its address with a "confirm" code (EmailCode.send_confirmation).
  # False when the code is wrong or used up.
  def prove_address!(user, code)
    return false unless EmailCode.confirm(user, code)

    user.update_column(:email_verified_at, Time.current)
  end

  # The live code this matches, or nil. Check 2FA (when the account has it) before #complete!.
  def match(email, code)
    EmailCode.match(normalize(email), code, purpose: PURPOSE)
  end

  # Uses up the code and returns the account, making it when the address had none. nil when
  # the code was used meanwhile, :signups_closed once a closing is announced, or :invalid when
  # the new account won't save.
  def complete!(email_code, email)
    email = normalize(email)
    user = account_for(email)
    return :signups_closed if user.nil? && SiteClosure.current
    return nil unless email_code.use!

    created = false
    unless user
      user = User.new(email: email, passwordless_signup: true)
      yield user if block_given?
      return :invalid unless save_new_account(user)

      created = true
    end
    if !created && unclaimed?(user)
      user.clear_credentials_for_email_claim!
      # That reset the posting address too, and mail to the old one isn't saved.
      UserMailer.posting_address_changed(user, requested: false).deliver_later
    end
    # On the web the 2FA code comes after this, so an unproven account with 2FA on isn't marked
    # proven by the emailed code alone.
    user.update_column(:email_verified_at, Time.current) unless unproven?(user) && user.otp_enabled?
    Completed.new(user: user, created: created)
  end

  # Where the account was made (users.signup_platform, for the welcome email and Admin Stats).
  def set_platform(user, platform)
    user.signup_platform = platform
  end

  # Two requests with the same code can't both get here (EmailCode#use!), but a sign-up by
  # password for the same address can land in between.
  def save_new_account(user)
    user.save
  rescue ActiveRecord::RecordNotUnique
    false
  end
end
