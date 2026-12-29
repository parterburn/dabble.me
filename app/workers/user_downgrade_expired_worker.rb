class UserDowngradeExpiredWorker
  include Sidekiq::Job

  sidekiq_options retry: false, queue: :default

  def perform
    downgrade_yearly
    downgrade_monthly
    remind_gifts
    downgrade_gifts
    remind_trials
    downgrade_trials
  end

  private

  # Only web payments count: App Store charges (apple_transaction_id) would otherwise keep a
  # cancelled web plan alive forever, and Apple's own state decides those (AppStore::Entitlement).
  # Any amount counts. A payment set to $0 (refunded or disputed) adds no time after a real one,
  # but on its own it still ends the plan a year later.
  def downgrade_yearly
    User.pro_only.yearly.not_forever.not_apple.joins(:payments)
        .where(payments: { apple_transaction_id: nil })
        .where("payments.amount >= 0")
        .having("COALESCE(MAX(payments.date) FILTER (WHERE payments.amount > 0), MAX(payments.date)) < ?", 375.days.ago)
        .group("users.id")
        .each { |user| downgrade(user) }
  end

  def downgrade_monthly
    User.pro_only.monthly.not_forever.not_apple.joins(:payments)
        .where(payments: { apple_transaction_id: nil })
        .where("payments.amount > ?", 1.00)
        .having("MAX(payments.date) < ?", 40.days.ago)
        .group("users.id")
        .each { |user| downgrade(user, skip_ids: [16094, 10763]) }
  end

  # A gift that ends (Gift): one email a week ahead. The "has ended" email still follows.
  def remind_gifts
    User.gifted.pro_only.not_forever.not_deleted.joins(:gift_redemption)
        .where(gift_redemptions: { reminded_at: nil, expires_at: Time.current..Gift::REMINDER_BEFORE.from_now })
        .find_each { |user| remind_gift(user) }
  end

  def remind_gift(user)
    # Claimed first, so a retried or doubled run never sends it twice.
    claimed = GiftRedemption.where(user_id: user.id, reminded_at: nil).update_all(reminded_at: Time.current)
    return unless claimed == 1

    user.reload
    # Paid, or on a lifetime gift, since the query: there's nothing ending.
    return if !user.gifted_pro? || user.lifetime_gift? || AppStore::Entitlement.active_subscription(user)

    UserMailer.gift_ending(user).deliver_now
  rescue StandardError => e
    # Not sent: free the claim so the next run tries again.
    GiftRedemption.where(user_id: user.id).update_all(reminded_at: nil)
    Sentry.set_user(id: user.id, email: user.email)
    Sentry.capture_exception(e, extra: { email_type: "gift_ending" })
  end

  # A gift has no payments; it ends at the redemption's expires_at. A lifetime
  # gift has none (and a "Forever" plan), so it never ends.
  def downgrade_gifts
    User.gifted.pro_only.not_forever.joins(:gift_redemption)
        .where("gift_redemptions.expires_at < ?", Time.current)
        .find_each { |user| downgrade(user, gift: true) }
  end

  # A web sign-up's two-week PRO trial (ProTrial): one "ends in 2 days" email, then Free.
  # The worker runs daily, so a trial ends at the first run after pro_trial_ends_at.
  def remind_trials
    User.trialing.pro_only.not_deleted
        .where(pro_trial_reminded_at: nil)
        .where(pro_trial_ends_at: Time.current..ProTrial::REMINDER_BEFORE.from_now)
        .find_each do |user|
          # Claimed first, so a retried or doubled run never sends it twice.
          # Only while it's still a trial: a subscription or gift may have replaced it since the query.
          claimed = User.trialing.pro_only.where(id: user.id, pro_trial_reminded_at: nil)
                        .update_all(pro_trial_reminded_at: Time.current)
          next unless claimed == 1

          user.reload
          # Bought PRO in the app meanwhile: the trial ends quietly into that subscription.
          next if AppStore::Entitlement.active_subscription(user)

          UserMailer.pro_trial_ending(user).deliver_now
        rescue StandardError => e
          # Not sent: free the claim so the next run tries again (and the end email still goes).
          User.where(id: user.id).update_all(pro_trial_reminded_at: nil)
          Sentry.set_user(id: user.id, email: user.email)
          Sentry.capture_exception(e, extra: { email_type: "pro_trial_ending" })
        end
  end

  # Checked again under the row lock: a gift or subscription that replaced the trial after
  # the query ran must not be overwritten with Free.
  def downgrade_trials
    User.trialing.pro_only
        .where(pro_trial_ends_at: ...Time.current)
        .find_each do |user|
          ended = user.with_lock { user.trial_pro? && user.pro_trial_ends_at&.past? && user.update(plan: "Free") }
          # An App Store subscription still paid for takes over (User#resume_apple_subscription).
          next unless ended && user.reload.is_free?

          email_downgraded(user, gift: false, trial: true)
        end
  end

  def downgrade(user, gift: false, skip_ids: [])
    # Stripe is still retrying the renewal, for up to three weeks: PRO stays until it gives up
    # (customer.subscription.deleted), as the emails about it say.
    return if user.payment_failed?

    if user.has_active_stripe_subscription?
      unless user.id.in?(skip_ids)
        Sentry.set_user(id: user.id, email: user.email)
        Sentry.set_tags(plan: user.plan)
        Sentry.capture_message("Downgrade attempt for active Stripe subscription user", level: :error, extra: { email: user.email, plan: user.plan })
      end
      return
    end

    return unless user.update(plan: "Free")
    # An App Store subscription still paid for takes over (User#resume_apple_subscription).
    return unless user.reload.is_free?

    email_downgraded(user, gift: gift, trial: false)
  end

  def email_downgraded(user, gift:, trial:)
    # A trial says when it ends two days ahead (remind_trials); that email is the only one.
    return if trial && user.pro_trial_reminded_at.present?

    UserMailer.downgraded(user, gift: gift, trial: trial).deliver_now
  rescue StandardError => e
    Sentry.set_user(id: user.id, email: user.email)
    Sentry.set_tags(plan: user.plan)
    Sentry.capture_exception(e, extra: { email_type: "downgrade_expired" })
  end
end
