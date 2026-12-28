# The daily reminder on Android phones (PushReminder), at the hour each one is set for. Apart from
# SendHourlyEntriesWorker, so nothing here can hold up the emails.
class SendPushRemindersWorker
  include Sidekiq::Job

  sidekiq_options retry: false, queue: :default

  def perform
    return unless PushReminder.configured?
    # Nothing to write in once Dabble Me has closed (SiteClosure).
    return if SiteClosure.closed?

    sent = 0
    PushReminder.joins(:user).where(users: { deleted_at: nil }).includes(:user).find_each do |reminder|
      sent += 1 if reminder.due? && reminder.deliver
    rescue StandardError => e
      # One phone that can't be reached doesn't stop the rest.
      Sentry.capture_exception(e, extra: { push_reminder_id: reminder.id })
    end
    Rails.logger.info("[SendPushRemindersWorker] sent #{sent} reminders")
    sent
  end
end
