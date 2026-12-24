# Today's entry as plain text, on every plan: the first page after sign-up (entries/_no_entries)
# and Write on a Free account (entries/new_today). Photos, formatting and other days are PRO, and
# go through EntriesController#create.
class TodayEntriesController < ApplicationController
  before_action :authenticate_user!

  # POST /today {body, date, inspiration_id}. Adds to the day's entry when there is one.
  def create
    first = current_user.entries.none?
    result = Mcp::EntryCreator.new(user: current_user).create(date_string: entry_date.iso8601, body_text: params[:body].to_s, inspiration_id: prompt_id)
    unless result[:success]
      redirect_back_or_to today_path, alert: "Write a few words first, then save."
      return
    end

    flash[:entry_saved] = true
    date = Date.iso8601(result[:entry][:date])
    redirect_to day_entry_path(year: date.year, month: date.month, day: date.day), notice: saved_notice(first)
  end

  private

  # The day the page was opened on. That's the writer's own today, from the browser, on the first
  # page (a new account is on the default time zone until they change it in Settings), and may be
  # yesterday when they wrote past midnight. Anything more than a day off is today instead.
  def entry_date
    date = Date.iso8601(params[:date].to_s)
    (date - @user_today).abs <= 1 ? date : @user_today
  rescue Date::Error
    @user_today
  end

  # The writing prompt that was showing, if they opened one.
  def prompt_id
    Inspiration.without_imports_or_email_or_tips.find_by(id: params[:inspiration_id].to_s)&.id if params[:inspiration_id].present?
  end

  def saved_notice(first)
    return "Entry saved." unless first
    return "Your first entry is saved." if current_user.frequency.blank?

    "Your first entry is saved. When our next email asks about your day, just reply and you'll have another."
  end
end
