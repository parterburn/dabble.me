# The first entry, written on the first page after sign-up (entries/_no_entries). Plain text, unlike
# EntriesController#create, and open to Free accounts too until they have an entry: nobody should
# meet a paywall before they've written anything.
class FirstEntriesController < ApplicationController
  before_action :authenticate_user!

  # POST /today {body, date}
  def create
    first = current_user.entries.none?
    unless first || current_user.is_pro?
      redirect_to today_path, alert: "You already have your first entry. Reply to any email from Dabble Me to write another."
      return
    end

    result = Mcp::EntryCreator.new(user: current_user).create(date_string: entry_date.iso8601, body_text: params[:body].to_s)
    unless result[:success]
      redirect_to today_path, alert: "Write a few words first, then save."
      return
    end

    date = Date.iso8601(result[:entry][:date])
    redirect_to day_entry_path(year: date.year, month: date.month, day: date.day), notice: saved_notice(first)
  end

  private

  # The writer's own today, from the browser: a new account is on the default time zone until they
  # change it in Settings. No two places are more than a day apart, so anything further off is wrong.
  def entry_date
    date = Date.iso8601(params[:date].to_s)
    (date - @user_today).abs <= 1 ? date : @user_today
  rescue Date::Error
    @user_today
  end

  def saved_notice(first)
    return "Entry saved." unless first
    return "Your first entry is saved." if current_user.frequency.blank?

    "Your first entry is saved. When our next email asks about your day, just reply and you'll have another."
  end
end
