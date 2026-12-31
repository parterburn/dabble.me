# Be sure to restart your server when you modify this file.

# Configure sensitive parameters which will be filtered from the log file.
# Journal body fields are private content — keep them out of logs and Sentry extras.
Rails.application.config.filter_parameters += [
  :password,
  :current_password,
  :password_confirmation,
  :access_token,
  # OAuth (Doorkeeper /oauth/token, /oauth/revoke, /oauth/introspect).
  :refresh_token,
  :client_secret,
  :code_verifier,
  /\Atoken\z/,
  :authorization,
  :otp_attempt,
  :otp_code,
  # Emailed sign-in and confirm codes (EmailCode).
  /\A(code|email_code)\z/,
  # Passkey setup from the app: setup_token stands in for the password for a few minutes.
  :setup_token,
  :passkey_setup_token,
  :challenge_token,
  :body,
  :raw_body,
  :html,
  :stripped_html,
  :original_email_body,
  :original_email,
  :text_body,
  # Mailgun's names for an inbound email's parts.
  "stripped-text",
  "stripped-signature",
  "message-headers",
  /\Asubject\z/i,
  :entry_template,
  # Settings → Entry templates: the list (app), and a template's name (web form).
  :entry_templates,
  :template_name,
  :gift_code, # a gift link's code (Gift) works for anyone who has it
  :first_name,
  :last_name,
  # What a writer searches their journal for: search[term] on the website, q in the app's API, and
  # the address of a search to go back to.
  /(?:\A|\[|%5B)term(?:\]|%5D|\z)/i,
  /\Aq\z/,
  :return_to,
  # Songs from a Journaling Suggestions moment (/api/v1/song_matches): listening history.
  :tracks,
  # Apple-signed transactions and notifications (they carry the account's appAccountToken).
  :signed_transaction,
  :signedPayload,
  :signedTransactionInfo,
  :signedRenewalInfo,
  # Where a browser gets its notifications, and the keys they're encrypted with (PushReminder).
  :push_reminder,
  /\Aentry\z/i,
  # Write's append-only fragment, posted as entry[added] when the day already has an entry.
  :added
]
