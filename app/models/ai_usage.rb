# Tokens and cost of one AI reflection (Entry::AiAssistant), for the admin's
# per-user AI cost and the monthly limit. Holds no entry text.
class AiUsage < ActiveRecord::Base
  # What one account's reflections can cost us in a calendar month, in dollars: about 100 of them.
  MONTHLY_LIMIT_USD = 2
  # Counted for a reflection with no recorded cost, such as one from a model RubyLLM has no price for.
  UNKNOWN_COST_USD = 0.02

  belongs_to :user

  validates :model, presence: true

  # By the calendar in the person's own time zone.
  def self.monthly_limit_reached?(user)
    month = Time.current.in_time_zone(user.send_timezone).all_month
    costs = user.ai_usages.where(created_at: month).pluck(:cost_usd)
    costs.sum { |cost| cost || UNKNOWN_COST_USD } >= MONTHLY_LIMIT_USD
  end

  # Logs a RubyLLM response. Never raises: a logging failure shouldn't cost
  # the writer their reflection.
  def self.record(user:, response:, requested_model:)
    tokens = response.tokens
    create!(
      user: user,
      model: response.model.presence || requested_model,
      input_tokens: tokens&.input.to_i,
      output_tokens: tokens&.output.to_i,
      cost_usd: response.cost&.total
    )
  rescue StandardError => e
    Sentry.capture_exception(e, level: :warning)
    nil
  end
end
