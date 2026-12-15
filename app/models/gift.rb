# A gifted year of PRO, or PRO for life, from a link like dabble.me/gift/<code>.
#
# GIFT_CODES lists the codes that work, comma-separated and case-insensitive:
# "family2026, friends:25, family:lifetime, team:lifetime:10". After the code,
# ":<number>" caps it at that many redemptions (without one a code works until
# it's removed from the list), and ":lifetime" makes it PRO for life instead of
# a year; the two can come in either order. Removing a code retires the link
# (it then sends people to the regular sign-up) but never takes PRO away from
# anyone who already redeemed it.
#
# A year's gift puts the account on PLAN for LENGTH. UserDowngradeExpiredWorker
# moves it back to Free once the year is up, and the person can subscribe like
# anyone else. A lifetime gift puts it on LIFETIME_PLAN with no end date
# (expires_at nil): "Forever" keeps it clear of every expiry check, and "Gift"
# keeps it out of paid metrics. An account redeems one gift, except that a
# lifetime gift can replace a year's gift (running or ended).
class Gift
  PLAN = "PRO Gift".freeze
  LIFETIME_PLAN = "PRO Gift Forever".freeze
  LENGTH = 1.year
  VALUE = "$40".freeze

  attr_reader :code, :limit

  def self.find(raw)
    wanted = normalize(raw)
    return if wanted.blank?

    gift = all.find { |g| ActiveSupport::SecurityUtils.secure_compare(g.code, wanted) }
    gift if gift&.available?
  end

  def self.all
    ENV.fetch("GIFT_CODES", "").split(",").filter_map { |entry| parse(entry) }
  end

  # "code", "code:25", "code:lifetime", "code:lifetime:25" (either order). A typo must not
  # quietly make a code unlimited, or turn a year's gift into a lifetime one (or the other way
  # round), so a code with anything else after it is skipped.
  def self.parse(entry)
    code, *options = entry.split(":", -1)
    code = normalize(code)
    return if code.blank?

    lifetime, limits = options.map { |option| normalize(option) }.partition { |option| option == "lifetime" }
    unless valid_options?(lifetime, limits)
      Rails.logger.warn("GIFT_CODES: skipping a code with an option that isn't a positive whole number or \"lifetime\"")
      return
    end

    new(code, limits.first&.to_i, lifetime: lifetime.any?)
  end

  # At most one "lifetime" and one cap, a whole number above zero.
  def self.valid_options?(lifetime, limits)
    lifetime.size <= 1 && limits.size <= 1 && limits.all? { |limit| limit.match?(/\A[1-9]\d*\z/) }
  end

  def self.normalize(raw)
    raw.to_s.strip.downcase
  end

  def initialize(code, limit = nil, lifetime: false)
    @code = code
    @limit = limit
    @lifetime = lifetime
  end

  def lifetime?
    @lifetime
  end

  def plan
    lifetime? ? LIFETIME_PLAN : PLAN
  end

  def available?
    limit.nil? || GiftRedemption.where(code: code).count < limit
  end

  # Not for an account that already has PRO (it would end a paid plan's
  # billing link) or one that has had a gift before. A trial (ProTrial) gives way to any gift.
  # A lifetime gift may replace a year's gift, running or ended, but never another lifetime gift.
  def redeemable_by?(user)
    earlier = GiftRedemption.find_by(user_id: user.id)
    lifetime? ? lifetime_redeemable_by?(user, earlier) : open_to_gift?(user) && earlier.nil?
  end

  def redeem!(user)
    return false unless redeemable_by?(user)

    redeemed = false
    User.transaction do
      # Two sign-ups racing for a capped code's last place: take turns, then check again.
      if limit
        User.connection.execute(User.sanitize_sql(["SELECT pg_advisory_xact_lock(hashtext(?))", "gift:#{code}"]))
        raise ActiveRecord::Rollback unless available?
      end
      # Checked again under the account's lock, so two tabs (or a gift and a purchase) can't
      # both go through.
      user.lock!
      raise ActiveRecord::Rollback unless redeemable_by?(user)

      record_redemption(user)
      move_to_plan(user)
      redeemed = true
    end
    redeemed
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    user.reload if user.persisted?
    false
  end

  private

  # Free, or on a trial (ProTrial), which gives way to any gift.
  def open_to_gift?(user)
    !user.is_pro? || user.trial_pro?
  end

  # Also over a year's gift, running or ended, but never over another lifetime gift.
  def lifetime_redeemable_by?(user, earlier)
    replaces_year = user.gifted_pro? && !user.lifetime_gift?
    (open_to_gift?(user) || replaces_year) && (earlier.nil? || earlier.expires_at.present?)
  end

  def move_to_plan(user)
    was_free = user.is_free?
    user.update!(plan: plan)
    # Same as a paid upgrade: put back the email days the Free plan cut to Sunday. (Not when a
    # lifetime gift replaces a year's, or after a trial (ProTrial): those days are already the
    # person's own.)
    user.update!(frequency: user.previous_frequency) if was_free && Array(user.previous_frequency).any?
  end

  # A lifetime gift over a year's gift (redeemable_by?) takes over its row, so the year's code,
  # if capped, gets that place back.
  def record_redemption(user)
    expires_at = lifetime? ? nil : LENGTH.from_now
    earlier = GiftRedemption.find_by(user_id: user.id)
    if earlier
      earlier.update!(code: code, expires_at: expires_at)
    else
      GiftRedemption.create!(user: user, code: code, expires_at: expires_at)
    end
  end
end
