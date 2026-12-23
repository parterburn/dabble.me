# A gift of PRO, for a year, some months or life, from a link like dabble.me/gift/<code>.
#
# GIFT_CODES lists the codes that work, comma-separated and case-insensitive:
# "family2026, friends:25, pals:3months:300, family:lifetime, team:lifetime:10".
# After the code, ":<number>" caps it at that many redemptions (without one a code
# works until it's removed from the list), and ":3months" (1 to 12) or ":lifetime"
# sets how long PRO lasts, instead of a year; length and cap can come in either
# order. Removing a code retires the link
# (it then sends people to the regular sign-up) but never takes PRO away from
# anyone who already redeemed it.
#
# A gift that ends puts the account on PLAN for its months. UserDowngradeExpiredWorker
# emails a reminder REMINDER_BEFORE the end, then moves the account back to Free, and
# the person can subscribe like anyone else. A lifetime gift puts it on LIFETIME_PLAN
# with no end date (expires_at nil): "Forever" keeps it clear of every expiry check,
# and "Gift" keeps it out of paid metrics. An account redeems one gift, except that a
# lifetime gift can replace one that ends (running or ended).
class Gift
  PLAN = "PRO Gift".freeze
  LIFETIME_PLAN = "PRO Gift Forever".freeze
  LIFETIME = "lifetime".freeze
  MONTHS = /\A([1-9]|1[0-2])months?\z/
  YEAR = 12
  MONTH_WORDS = %w[one two three four five six seven eight nine ten eleven].freeze
  REMINDER_BEFORE = 7.days
  # What PRO costs, in dollars, for a gift's value.
  MONTHLY_PRICE = 4
  YEARLY_PRICE = 40

  attr_reader :code, :limit, :months

  # The gift for a code that can still be redeemed.
  def self.find(raw)
    gift = listed(raw)
    gift if gift&.available?
  end

  # The gift for a code in GIFT_CODES, even one that is used up.
  def self.listed(raw)
    wanted = normalize(raw)
    return if wanted.blank?

    all.find { |g| ActiveSupport::SecurityUtils.secure_compare(g.code, wanted) }
  end

  def self.all
    ENV.fetch("GIFT_CODES", "").split(",").filter_map { |entry| parse(entry) }
  end

  # "code", "code:25", "code:3months", "code:lifetime:25" (either order). A typo must not
  # quietly make a code unlimited, or change how long its gift lasts, so a code with anything
  # else after it is skipped.
  def self.parse(entry)
    code, *options = entry.split(":", -1).map { |part| normalize(part) }
    return if code.blank?

    lengths, limits = options.partition { |option| option == LIFETIME || option.match?(MONTHS) }
    unless valid_options?(lengths, limits)
      Rails.logger.warn("GIFT_CODES: skipping a code with an option that isn't a positive whole number, \"3months\" (1 to 12) or \"lifetime\"")
      return
    end

    new(code, limits.first&.to_i, **length_option(lengths.first))
  end

  def self.length_option(option)
    return { lifetime: true } if option == LIFETIME

    { months: option ? option[MONTHS, 1].to_i : YEAR }
  end

  # At most one length and one cap, a whole number above zero.
  def self.valid_options?(lengths, limits)
    lengths.size <= 1 && limits.size <= 1 && limits.all? { |limit| limit.match?(/\A[1-9]\d*\z/) }
  end

  def self.normalize(raw)
    raw.to_s.strip.downcase
  end

  def initialize(code, limit = nil, lifetime: false, months: YEAR)
    @code = code
    @limit = limit
    @lifetime = lifetime
    @months = months
  end

  def lifetime?
    @lifetime
  end

  # How long it lasts, to follow "my" or "the": "year" or "three months".
  def length
    return "year" if months == YEAR

    "#{MONTH_WORDS[months - 1]} #{'month'.pluralize(months)}"
  end

  # The same standing on its own: "a year" or "three months".
  def full_length
    months == YEAR ? "a year" : length
  end

  # What is given: "a year of PRO", "three months of PRO" or "PRO for life".
  def name
    lifetime? ? "PRO for life" : "#{full_length} of PRO"
  end

  # What it would cost, at the yearly price once that is cheaper.
  def value
    "$#{[months * MONTHLY_PRICE, YEARLY_PRICE].min}"
  end

  def plan
    lifetime? ? LIFETIME_PLAN : PLAN
  end

  def available?
    limit.nil? || GiftRedemption.where(code: code).count < limit
  end

  # Not for an account that already has PRO (it would end a paid plan's
  # billing link) or one that has had a gift before. A trial (ProTrial) gives way to any gift.
  # A lifetime gift may replace a gift that ends, running or ended, but never another lifetime gift.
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

  # Also over a gift that ends, running or ended, but never over another lifetime gift.
  def lifetime_redeemable_by?(user, earlier)
    replaces_gift = user.gifted_pro? && !user.lifetime_gift?
    (open_to_gift?(user) || replaces_gift) && (earlier.nil? || earlier.expires_at.present?)
  end

  def move_to_plan(user)
    was_free = user.is_free?
    user.update!(plan: plan)
    # A new account gets an email every day, like a trial's (ProTrial). For one that was on Free,
    # same as a paid upgrade: put back the email days the Free plan cut to Sunday. (Not when a
    # lifetime gift replaces another, or after a trial: those days are already the person's own.)
    days = user.welcome_email_after_gift ? User::EMAIL_DAYS : user.previous_frequency
    user.update!(frequency: days) if was_free && Array(days).any?
  end

  # A lifetime gift over one that ends (redeemable_by?) takes over its row, so the earlier code,
  # if capped, gets that place back.
  def record_redemption(user)
    expires_at = lifetime? ? nil : months.months.from_now
    earlier = GiftRedemption.find_by(user_id: user.id)
    if earlier
      earlier.update!(code: code, expires_at: expires_at)
    else
      GiftRedemption.create!(user: user, code: code, expires_at: expires_at)
    end
  end
end
