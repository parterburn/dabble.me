# frozen_string_literal: true

# What Settings and the list down its side (shared/_settings_nav) show of the writer's own.
module SettingsHelper
  # Beside Templates down the side of Settings. None on a Free account.
  def templates_count
    EntryTemplates.usable(current_user).size
  end

  # Settings has its Past entry filters card once one of these applies to the journal.
  def past_entry_filters?
    past_words_filter? || past_year_filter?
  end

  # Words to leave out: once there are a few entries for a past one to be picked from.
  def past_words_filter?
    return @past_words_filter if defined?(@past_words_filter)

    @past_words_filter = current_user.entries.count > 5
  end

  # Only the past year: for a journal that goes back further.
  def past_year_filter?
    return @past_year_filter if defined?(@past_year_filter)

    @past_year_filter = current_user.is_pro? && current_user.entries.exists?(date: ...1.year.ago)
  end

  # The plan in Settings' Plan card: "PRO Yearly". A gift or trial is just PRO, and says when it ends.
  def plan_pill
    ["PRO", (current_user.plan_frequency unless current_user.gifted_pro? || current_user.trial_pro?)].compact.join(" ")
  end

  # { on: "December 14, 2027", will_renew: }, or nil when we don't know. Gumroad and PayPal don't say, and
  # a failed payment has a notice of its own. Stripe's is only what's already cached.
  def plan_renewal
    return if current_user.lifetime_pro? || current_user.payment_failed_at.present?

    found = current_user.plan_type_unlinked == "Apple" ? apple_renewal : WebSubscription.cached(current_user)
    return unless found.present? && found[:expires_at].future?

    zone = current_user.send_timezone.presence || "UTC"
    { on: found[:expires_at].in_time_zone(zone).strftime("%B %-d, %Y"), will_renew: found[:will_renew] }
  end

  def ask_stripe_for_renewal?
    WebSubscription.applies?(current_user) && WebSubscription.cached(current_user).nil?
  end

  private

  # Nothing until Apple has said whether it renews.
  def apple_renewal
    subscription = current_user.apple_subscriptions.find { |s| s.entitles_pro? && !s.lifetime? }
    return if subscription.nil? || subscription.expires_at.nil? || subscription.auto_renew.nil?

    { expires_at: subscription.expires_at, will_renew: subscription.auto_renew }
  end
end
