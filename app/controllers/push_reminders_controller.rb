# Settings → Daily reminder, on an Android phone (daily_reminder.js). Always about the browser
# that's asking: its sign-in (Current.user_session) says which reminder is meant.
class PushRemindersController < ApplicationController
  before_action :authenticate_user!

  def update
    reminder = PushReminder.turn_on(Current.user_session, reminder_params)
    return head :no_content if reminder.persisted? && reminder.errors.empty?

    render json: { errors: reminder.errors.full_messages }, status: :unprocessable_content
  end

  def destroy
    PushReminder.where(user_session: Current.user_session).delete_all
    head :no_content
  end

  private

  def reminder_params
    params.expect(push_reminder: %i[endpoint p256dh_key auth_key hour])
  end
end
