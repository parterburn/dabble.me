# frozen_string_literal: true

module Admin
  # What PRO Lifetime has brought in, all time, for Admin Stats. It reads the Payment rows the
  # two checkouts that sell Lifetime write: StripeLifetime::Ledger and AppStore::Subscriptions.
  # Gumroad, PayPal and PayHere never sold it, and gifts and plans set by hand write no such row.
  #
  # Purchases outlive their accounts, so a deleted account's payment still counts.
  class LifetimeRevenue
    # The comment AppStore::Subscriptions.record_payments writes, followed by the price in
    # another currency ("Apple Lifetime (EUR 99.00)") when it wasn't US dollars.
    APPLE_COMMENT = "Apple Lifetime"
    FOREIGN_PRICE = /\A#{APPLE_COMMENT} \(([A-Z]{3}) (\d+(?:\.\d+)?)\)/
    PROVIDERS = { stripe: "Stripe", apple: "App Store" }.freeze

    Purchase = Data.define(:provider, :user_id, :cents, :foreign, :returned) do
      def kept? = !returned
      def counted? = kept? && cents.positive?
      def foreign? = kept? && !counted? && foreign.present?
    end

    def total_cents = counted.sum(&:cents)
    def count = counted.size
    def returned_count = purchases.count(&:returned)
    def foreign_count = foreign.size

    # [{ label:, count:, cents: }] for each provider.
    def providers
      PROVIDERS.map do |provider, label|
        group = counted.select { |purchase| purchase.provider == provider }
        { label: label, count: group.size, cents: group.sum(&:cents) }
      end
    end

    # { "EUR" => 198.0 }: what was paid in each other currency, left out of the dollar total.
    def foreign_totals
      foreign.map(&:foreign).group_by(&:first).sort.to_h.transform_values { |prices| prices.sum(&:last) }
    end

    # App Store purchases in effect with no Payment: free, unclaimed, or sent without a price.
    def unpriced_count = unpriced.size

    # Accounts on Lifetime now with no purchase behind them, such as "PRO Forever" set by hand.
    def unpaid_account_count
      @unpaid_account_count ||= begin
        paid = purchases.select { |purchase| purchase.counted? || purchase.foreign? }.filter_map(&:user_id)
        User.not_deleted.paid_pro.forever.where.not(id: paid | unpriced.filter_map(&:user_id)).count
      end
    end

    private

    def counted = @counted ||= purchases.select(&:counted?)
    def foreign = @foreign ||= purchases.select(&:foreign?)

    def purchases
      @purchases ||= stripe_purchases + apple_purchases
    end

    def stripe_purchases
      payments = Payment.where.not(stripe_invoice_id: nil).where("comments LIKE ?", "#{StripeLifetime::Ledger::COMMENT}%").select(:user_id, :amount, :comments)
      payments.map do |payment|
        Purchase.new(provider: :stripe, user_id: payment.user_id, cents: cents(payment), foreign: nil,
                     returned: StripeLifetime::Ledger.noted?(payment))
      end
    end

    # Apple's refunds are on the AppleSubscription, which is never deleted; the Payment keeps its amount.
    def apple_purchases
      apple_payments.map do |payment|
        subscription = subscriptions_by_transaction[payment.apple_transaction_id]
        Purchase.new(provider: :apple, user_id: subscription&.user_id || payment.user_id, cents: cents(payment),
                     foreign: foreign_price(payment), returned: subscription.present? && !subscription.entitles_pro?)
      end
    end

    def apple_payments
      @apple_payments ||= Payment.where(apple_transaction_id: subscriptions_by_transaction.keys)
                                 .or(Payment.where.not(apple_transaction_id: nil).where("comments LIKE ?", "#{APPLE_COMMENT}%"))
                                 .select(:user_id, :amount, :comments, :apple_transaction_id).to_a
    end

    def subscriptions
      @subscriptions ||= AppleSubscription.where(product_id: AppStore::LIFETIME_PRODUCT_ID, environment: AppStore::PRODUCTION).to_a
    end

    def subscriptions_by_transaction
      @subscriptions_by_transaction ||= subscriptions.each_with_object({}) do |subscription, memo|
        transaction_ids(subscription).each { |id| memo[id] = subscription }
      end
    end

    def unpriced
      @unpriced ||= begin
        recorded = apple_payments.to_set(&:apple_transaction_id)
        subscriptions.select { |s| s.entitles_pro? && transaction_ids(s).none? { |id| recorded.include?(id) } }
      end
    end

    def transaction_ids(subscription)
      [subscription.original_transaction_id, subscription.last_transaction_id].compact_blank.uniq
    end

    def foreign_price(payment)
      match = FOREIGN_PRICE.match(payment.comments.to_s)
      [match[1], BigDecimal(match[2])] if match
    end

    def cents(payment) = (payment.amount.to_d * 100).round
  end
end
