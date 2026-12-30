# Tokens and cost of one AI reflection (Entry::AiAssistant), for the admin's
# per-user AI cost and the daily limit. Holds no entry text.
class AiUsage < ActiveRecord::Base
  # Reflections a person can ask for in a day, by the clock in their own time zone.
  DAILY_LIMIT = 10

  belongs_to :user

  validates :model, presence: true

  def self.daily_limit_reached?(user)
    today = Time.current.in_time_zone(user.send_timezone).all_day
    user.ai_usages.where(created_at: today).count >= DAILY_LIMIT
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
