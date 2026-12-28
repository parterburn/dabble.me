# frozen_string_literal: true

class Newsletter
  # Works out who gets which variant of a newsletter, and queues the emails.
  # Run through `rake newsletter:send`.
  class Send
    BATCH_SIZE = 500

    # plan limits the send to "pro" or "free". limit caps how many emails
    # one run queues, for building up a new sending domain a day at a time.
    def initialize(newsletter, plan: nil, limit: nil)
      @newsletter = newsletter
      @plans = plan ? [plan] : newsletter.plans
      @limit = limit
    end

    # { variant name => [user ids] } for everyone not yet sent this newsletter,
    # the most recently active first. A limited run then starts with the people
    # least likely to bounce, and leaves dormant accounts for the last runs.
    def plan
      @plan ||= unsent_by_variant.transform_values { |ids| most_recently_active_first(ids) }
    end

    # The people this run would email: everyone planned, up to the limit.
    def queue
      ids = plan.values.flatten
      @limit ? ids.first(@limit) : ids
    end

    def already_delivered
      @newsletter.delivered_user_ids.size
    end

    # Reasons this newsletter must not go out yet. Empty when it is ready.
    def blockers
      blockers = []
      blockers << "letter.md still has a TODO in it" if @newsletter.letter.unfinished?
      blockers << "MAILING_ADDRESS is not set; the footer needs a postal address" if ENV["MAILING_ADDRESS"].blank?
      blockers << gift_blocker if @newsletter.letter.uses?("gift_url")
      blockers.compact
    end

    # Queues one job per person, spaced so at most `per_minute` go out a minute.
    def deliver!(per_minute:)
      raise Newsletter::Error, blockers.join("; ") if blockers.any?

      gap = 60.0 / per_minute
      queue.each_with_index do |user_id, index|
        NewsletterDeliveryJob.set(wait: (index * gap).seconds).perform_later(user_id, @newsletter.key)
      end.size
    end

    private

    def unsent_by_variant
      people = @newsletter.variants.select { |variant| @plans.include?(variant.plan) }.to_h { |variant| [variant.name, []] }
      delivered = @newsletter.delivered_user_ids.to_set
      @plans.each do |audience_plan|
        @newsletter.audience(audience_plan).in_batches(of: BATCH_SIZE) do |batch|
          ids = batch.pluck(:id).reject { |id| delivered.include?(id) }
          counts = @newsletter.entry_counts(ids)
          ids.each { |id| people[@newsletter.variant_name(audience_plan, counts.fetch(id, 0))] << id }
        end
      end
      people
    end

    def most_recently_active_first(user_ids)
      last_active = @newsletter.last_active(user_ids)
      user_ids.sort_by { |id| [-last_active.fetch(id, 0).to_i, id] }
    end

    # The gift link reaches everyone who gets the letter, and whoever they pass it to.
    def gift_blocker
      gift = Newsletter.gift
      return "NEWSLETTER_GIFT_CODE is not a code in GIFT_CODES" unless gift
      return "the gift code in NEWSLETTER_GIFT_CODE has no cap; add one in GIFT_CODES" unless gift.limit

      "the gift code in NEWSLETTER_GIFT_CODE is used up" unless gift.available?
    end
  end
end
