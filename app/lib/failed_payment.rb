# frozen_string_literal: true

# A PRO renewal that Stripe couldn't charge and is still retrying. Stripe tries TRIES times over
# about three weeks (Billing > Revenue recovery > Retries), then cancels the subscription. Until then
# the account keeps PRO, gets an email at the first failure and one before the last try, and
# sees a notice on the site, in the daily email and in the app (/api/v1/me).
#
# Driven by Stripe's webhooks (config/initializers/stripe.rb). Nothing here asks Stripe.
module FailedPayment
  TRIES = 5
  # Longer than Stripe retries for, and as long as its invoice page's link lasts: a failure whose
  # ending never reached us stops showing.
  STALE_AFTER = 30.days

  module_function

  def open?(user)
    user.payment_failed_at.present? && user.payment_failed_at > STALE_AFTER.ago && subscriber?(user)
  end

  # From invoice.payment_failed, once per try. Each email goes out once per invoice, however
  # often Stripe delivers the event.
  def record!(user, invoice)
    email = user.with_lock { store!(user, invoice) if retrying?(user, invoice) }
    send_email(user, email) if email
  end

  # If it can't be queued, it counts as unsent and this raises, so Stripe delivers the event again.
  def send_email(user, email)
    UserMailer.payment_failed(user, last_try: email == :last_try).deliver_later
  rescue StandardError
    email == :first ? clear!(user) : user.update_columns(payment_last_try_at: nil)
    raise
  end

  # Returns the email now due: :first, :last_try or nil. Written straight to the columns, since
  # none of the account's callbacks (Stripe sync, plan changes) apply.
  def store!(user, invoice)
    clear!(user) if user.payment_failed_invoice_id != invoice.id
    first = user.payment_failed_at.nil?
    last_try = invoice.attempt_count.to_i == TRIES - 1 && user.payment_last_try_at.nil?
    user.update_columns(payment_failed_invoice_id: invoice.id, payment_failed_url: invoice.hosted_invoice_url,
                        payment_failed_at: user.payment_failed_at || Time.current)
    user.update_columns(payment_last_try_at: Time.zone.at(invoice.next_payment_attempt)) if last_try

    if last_try then :last_try
    elsif first then :first
    end
  end

  # Only the invoice that failed: an earlier one's payment can be delivered again.
  def paid!(user, invoice)
    user.with_lock { clear!(user) if user.payment_failed_invoice_id == invoice.id }
  end

  # The subscription is over. Its last invoice's ID stays, with no failure time, so a failure of
  # it that Stripe delivers late isn't taken for a new one (see retrying?). An unpaid renewal of
  # another subscription (someone who cancelled and subscribed again) is left alone.
  def ended!(user, subscription)
    invoice = subscription.try(:latest_invoice)
    user.with_lock do
      next if user.payment_failed_at.present? && user.payment_failed_invoice_id != invoice

      clear!(user)
      user.update_columns(payment_failed_invoice_id: invoice)
    end
  end

  def clear!(user)
    return if user.payment_failed_at.nil?

    user.update_columns(payment_failed_at: nil, payment_failed_invoice_id: nil, payment_failed_url: nil,
                        payment_last_try_at: nil)
  end

  # One sentence for the site, the daily email and the app.
  def notice(user)
    ends = last_try_on(user)
    return "Your PRO payment didn't go through, so PRO ends #{ends} unless it's paid." if ends

    "Your PRO payment didn't go through."
  end

  # "Friday, December 26" where they live, or nil until the last try is next.
  def last_try_on(user)
    user.payment_last_try_at&.in_time_zone(user.send_timezone.presence || "UTC")&.strftime("%A, %B %-d")
  end

  # Only renewals: someone whose first payment fails is still on Stripe's checkout page. No next
  # try means Stripe is about to cancel, which sends its own email. An event that arrives late,
  # after the invoice was paid or its subscription ended, is ignored.
  def retrying?(user, invoice)
    return false if user.payment_failed_invoice_id == invoice.id && user.payment_failed_at.nil?

    subscriber?(user) && invoice.billing_reason == "subscription_cycle" && invoice.next_payment_attempt.present? &&
      invoice.hosted_invoice_url.present? && !user.payments.exists?(stripe_invoice_id: invoice.id)
  end

  def subscriber?(user)
    user.is_pro? && user.plan_type_unlinked == "Stripe" && !user.lifetime_pro?
  end
end
