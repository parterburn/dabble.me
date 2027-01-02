class UserMailer < ActionMailer::Base
  helper.extend(ApplicationHelper)
  helper ApplicationHelper
  helper EntriesHelper
  helper SecurityEmailHelper
  helper :application

  default from: "Dabble Me Support <hello@#{ENV['MAIN_DOMAIN']}>"

  def welcome_email(user)
    @user = user
    @user.increment!(:emails_sent)
    @user.update_columns(last_sent_at: Time.now)
    email = mail(from: "Dabble me. <#{user.user_key}@#{ENV['SMTP_DOMAIN']}>", to: user.cleaned_to_address, subject: "Let's write your first Dabble Me entry")
    email.mailgun_options = {tag: 'Welcome'}
  end

  def second_welcome_email(user)
    @user = user
    @user.increment!(:emails_sent)
    @first_entry = user.entries.first
    if @first_entry.present?
      @first_entry_image_url = @first_entry.image_url_cdn(expires: :email)
      # The photo's link expires once PhotoLink is on; the entry's page doesn't.
      day = @first_entry.date
      @first_entry_image_link = PhotoLink.configured? ? day_entry_url(year: day.year, month: day.month, day: day.day) : @first_entry_image_url
    end
    email = mail(from: "Dabble me. <#{user.user_key}@#{ENV['SMTP_DOMAIN']}>", to: user.cleaned_to_address, subject: 'Congrats on writing your first entry!')
    email.mailgun_options = {tag: 'Welcome'}
  end

  def thanks_for_paying(user)
    @user = user
    @user.increment!(:emails_sent)
    email = mail(from: "Dabble me. <#{user.user_key}@#{ENV['SMTP_DOMAIN']}>", to: user.cleaned_to_address, subject: 'Thanks for subscribing to Dabble Me PRO!')
    email.mailgun_options = {tag: 'Thanks'}
  end

  # Two days before a web sign-up's PRO trial (ProTrial) ends: what changes, and how to keep PRO.
  def pro_trial_ending(user)
    @user = user
    @ends_on = user.pro_trial_ends_on
    @entry_count = user.entries.count
    # PRO Lifetime (StripeLifetime) once it's on sale; the email leaves it out until then.
    @lifetime_price = StripeLifetime.display_price if defined?(StripeLifetime)
    @user.increment!(:emails_sent)
    email = mail(to: user.cleaned_to_address, subject: "Your Dabble Me PRO trial ends #{@ends_on}")
    email.mailgun_options = {tag: 'Trial Ending'}
  end

  # A PRO renewal didn't go through (FailedPayment). Sent at the first failure, and again before
  # Stripe's last try (last_try: true). Not sent if it was paid while this waited in the queue.
  def payment_failed(user, last_try: false)
    return unless user.payment_failed?

    @user = user
    @last_try_on = FailedPayment.last_try_on(user) if last_try
    @pay_url = failed_payment_url(token: user.failed_payment_token)
    @user.increment!(:emails_sent)
    subject = "Your Dabble Me payment didn't go through"
    subject = "Your Dabble Me PRO ends #{@last_try_on} unless it's paid" if @last_try_on
    email = mail(to: user.cleaned_to_address, subject: subject)
    email.mailgun_options = { tag: "Payment Failed" }
  end

  # Stripe gave up on the renewal and cancelled the subscription: the account is now Free.
  def payment_failed_downgrade(user)
    @user = user
    @user.increment!(:emails_sent)
    email = mail(to: user.cleaned_to_address, subject: "Your Dabble Me PRO has ended: the payment didn't go through")
    email.mailgun_options = { tag: "Downgraded" }
  end

  # A week before a gift of PRO (Gift) ends: what changes, and how to keep PRO.
  def gift_ending(user)
    @user = user
    @ends_on = user.gift_expires_on
    @entry_count = user.entries.count
    @user.increment!(:emails_sent)
    email = mail(to: user.cleaned_to_address, subject: "Your gift of Dabble Me PRO ends #{@ends_on}")
    email.mailgun_options = { tag: "Gift Ending" }
  end

  # gift: true when the PRO that ended was a gift (Gift), not a subscription; trial: true
  # for a sign-up's two-week trial (ProTrial) that ended without its reminder going out;
  # lifetime: true when a Lifetime payment was refunded or disputed (StripeLifetime).
  def downgraded(user, gift: false, trial: false, lifetime: false)
    @user = user
    @gift = gift
    @trial = trial
    @lifetime = lifetime
    @user.increment!(:emails_sent)
    subject = 'Your Dabble Me PRO has ended'
    subject = 'Your Dabble Me PRO trial has ended' if trial
    subject = 'Your gift of Dabble Me PRO has ended' if gift
    email = mail(to: user.cleaned_to_address, subject: subject)
    email.mailgun_options = {tag: 'Downgraded'}
  end

  # A payment notification that wasn't recorded. PaymentsController passes the
  # provider, why it was refused, and the account it matched, if any.
  def no_user_here(params, provider: nil, reason: nil, user_id: nil)
    @params = params.to_h
    @provider = provider
    @reason = reason
    @user = User.find_by(id: user_id) if user_id
    mail(to: "hello@#{ENV['MAIN_DOMAIN']}", subject: '[REFUND REQUIRED] Payment Without a User')
  end

  # Apple charged an account that's already PRO through the web (Stripe, Gumroad, PayPal or
  # Forever). AppStore::Subscriptions sends it once per Apple charge.
  def apple_double_billing(user, transaction_id)
    @user = user
    @transaction_id = transaction_id
    mail(to: "hello@#{ENV['MAIN_DOMAIN']}", subject: '[REFUND REQUIRED] Apple charged a web subscriber')
  end

  def lifetime_bought_twice(user)
    @user = user
    mail(to: "hello@#{ENV['MAIN_DOMAIN']}", subject: '[REFUND REQUIRED] Lifetime bought in the app and on the web')
  end

  # Tells support that an emailed entry did not save. Never pass it the entry's text or the
  # email's subject, which can hold the writer's words.
  def failed_entry(user, errors)
    @user = user
    @errors = errors
    email = mail(to: "hello@#{ENV['MAIN_DOMAIN']}", subject: "Error saving entry for user #{user.id}")
    email.mailgun_options = {tag: 'EntryError'}
  end

  # Tells the writer the same thing, once per email. It asks them to send the
  # entry again, not to reply: a reply would bring the entry to support. Leave
  # the email's subject out: a stranger could use it to send their own words.
  def entry_failed(user, errors)
    @user = user
    @reason = "#{errors.chomp('.')}." if errors.present?
    @date_refused = errors.to_s.start_with?("Date ")
    email = mail(to: user.cleaned_to_address, subject: "Your Dabble Me entry didn't save")
    email.mailgun_options = { tag: "EntryFailed" }
  end

  # An email from this account's address went to an old or mistyped posting
  # address, so it wasn't saved. This goes to the account's own address. Like failed_entry, the internal notice when
  # a known user's save fails, it does not include the journal text.
  def entry_not_saved(user)
    @user = user
    email = mail(to: user.cleaned_to_address, subject: "Your Dabble Me entry was not saved")
    email.mailgun_options = { tag: "EntryNotSaved" }
  end

  # The link opens the app, which asks for a sign-in before the download.
  def export_ready(export)
    @export = export
    @user = export.user
    @export_url = export_url(export)
    email = mail(to: @user.email, subject: 'Your Dabble Me export is ready')
    email.mailgun_options = { tag: 'Export' }
  end

  def export_failed(export)
    @user = export.user
    @settings_url = export_entries_url
    email = mail(to: @user.email, subject: "We couldn't finish your Dabble Me export")
    email.mailgun_options = { tag: 'Export' }
  end

  # Sent after the user resets their posting address. It comes from the new
  # address, so they can save it to their contacts straight from this email.
  # requested: false when their first emailed-code sign-in reset it (EmailSignIn).
  # reason: :reset when an unclaimed account's password reset rotated it.
  def posting_address_changed(user, requested: true, reason: nil)
    @user = user
    @requested = requested
    @reason = reason || (requested ? :requested : :sign_in)
    @user.increment!(:emails_sent)
    email = mail(from: "Dabble me. <#{user.user_key}@#{ENV['SMTP_DOMAIN']}>", to: user.cleaned_to_address, subject: "Your new Dabble Me posting address")
    email.mailgun_options = { tag: "Security" }
  end

  # The code for passwordless sign-in or sign-up (EmailSignIn). Sent to the address as typed,
  # which may have no account yet. The code leads the subject so it shows in the notification
  # and iOS can offer it above the keyboard.
  def sign_in_code(email, code, new_account:)
    @code = code
    @new_account = new_account
    email = mail(to: email, subject: "#{code} is your Dabble Me code")
    email.mailgun_options = { tag: "Security" }
  end

  # Confirms an account change on an account with no password (EmailCode purpose "confirm").
  def confirmation_code(user, code)
    @user = user
    @code = code
    email = mail(to: user.cleaned_to_address, subject: "#{code} is your Dabble Me confirmation code")
    email.mailgun_options = { tag: "Security" }
  end

  # To the address an account asked to move to, before it moves (EmailCode.send_new_email_code).
  # The address comes in with the code, fixed when the code was made: the mail job loads the user
  # again later, by when pending_email may name another inbox.
  def new_email_code(user, code, address)
    @user = user
    @code = code
    @address = address
    email = mail(to: address, subject: "#{code} is your Dabble Me code to confirm this email")
    email.mailgun_options = { tag: "Security" }
  end

  # To the old address once the account has moved to a new one.
  def email_changed(user, old_email)
    @user = user
    @old_email = old_email
    email = mail(to: old_email, subject: "Your Dabble Me email was changed")
    email.mailgun_options = { tag: "Security" }
  end

  def passkey_added(user, nickname)
    @user = user
    @nickname = nickname
    @user.increment!(:emails_sent)
    email = mail(to: user.cleaned_to_address, subject: "Passkey added to your Dabble Me account")
    email.mailgun_options = { tag: "Security" }
  end

  def two_factor_disabled(user)
    @user = user
    @user.increment!(:emails_sent)
    email = mail(to: user.cleaned_to_address, subject: "Two-factor authentication was turned off on your Dabble Me account")
    email.mailgun_options = { tag: "Security" }
  end

  # Sent when the user approves a new third-party OAuth app (Claude, ChatGPT, other MCP
  # clients), so a consent-phishing approval doesn't go unnoticed.
  def oauth_app_connected(user, app_name, redirect_host: nil, verified: false)
    @user = user
    @app_name = app_name
    @redirect_host = redirect_host
    @verified = verified
    @user.increment!(:emails_sent)
    email = mail(to: user.cleaned_to_address, subject: "New app connected to your Dabble Me account")
    email.mailgun_options = { tag: "Security" }
  end

  # A connected app's old refresh token came back after it had been replaced
  # (OauthRefreshReuse): the app was disconnected in case someone copied it.
  def oauth_refresh_token_reused(user, app_name)
    @user = user
    @app_name = app_name
    @user.increment!(:emails_sent)
    email = mail(to: user.cleaned_to_address, subject: "We disconnected #{app_name} from your Dabble Me account")
    email.mailgun_options = { tag: "Security" }
  end

  # Sent when an admin schedules an account for deletion. Uses the same grace
  # period as self-deletion (DeleteUserJob::DELAY); signing back in cancels it.
  def account_deletion_scheduled(user)
    @user = user
    @entry_count = user.entries.count
    @sign_in_url = new_user_session_url
    email = mail(to: user.cleaned_to_address, subject: "Your Dabble Me account is scheduled for deletion")
    email.mailgun_options = { tag: "Security" }
  end
end
