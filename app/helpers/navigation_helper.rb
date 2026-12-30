# The signed-in navigation (shared/_navbar, shared/_section_nav): which of its
# five places a page belongs to, and the links under Journal and Settings.
module NavigationHelper
  # The pages listed under Journal and Settings in shared/_section_nav.
  JOURNAL_LIST_ACTIONS = %w[index spotify review calendar].freeze
  SETTINGS_CONTROLLERS = %w[registrations entry_templates import exports email_changes].freeze
  ADMIN_CONTROLLERS = %w[admin inspirations payments].freeze

  # :today, :journal, :write, :search, :settings, or nil for a page outside all five.
  def nav_place
    return :settings if controller_path.in?(SETTINGS_CONTROLLERS + ADMIN_CONTROLLERS)
    return :search if controller_path == "searches"
    return unless controller_path == "entries"

    case action_name
    when "today" then :today
    when "new", "create" then :write
    else :journal
    end
  end

  # One of the pages under Journal, which have links to each other.
  def journal_list?
    user_signed_in? && nav_place == :journal && action_name.in?(JOURNAL_LIST_ACTIONS)
  end

  # One of the pages under Settings. Admin pages have their own row of tabs (admin/_header).
  def settings_page?
    user_signed_in? && controller_path.in?(SETTINGS_CONTROLLERS)
  end

  # Whether a pull loads the page again in an iPhone's Home Screen app (pull_to_refresh.js). Not a page
  # that came from sending a form, which would send it again, nor Random, which would
  # swap the entry for another, and nowhere with something to fill in.
  def refreshable_page?
    user_signed_in? && request.get? && nav_place.in?(%i[today journal search]) && action_name != "random"
  end

  # Whether a page ends with the site's own links (shared/_footer). Signed in, only Settings does.
  def footer?
    !user_signed_in? || (controller_path == "registrations" && !action_name.in?(%w[security delete_account]))
  end

  # Where a link to Stats goes: all years, or the only one there is.
  def stats_path
    @stats_path ||= begin
      first, last = current_user.entries.unscope(:order).pick("min(date)", "max(date)")
      rewind_path(first && first.year == last.year ? last.year : "all")
    end
  end

  # [label, path, current?] for each page under Journal.
  def journal_links
    photos = params[:group] == "photos"
    [
      ["Entries", entries_path, action_name == "index" && !photos],
      ["Calendar", entries_calendar_path, action_name == "calendar"],
      ["Photos", group_entries_path("photos"), action_name == "index" && photos],
      ["Songs", spotify_path, action_name == "spotify"],
      ["Stats", stats_path, action_name == "review"]
    ]
  end

  # Where a year down the side goes, or a month in it ("03"): on Songs, Stats and Calendar to that year or
  # month there, and otherwise to its entries. Calendar opens a year at January, or at the first entry's month.
  def journal_year_path(year, month = nil)
    case action_name
    when "spotify" then spotify_path(year: year)
    when "review" then rewind_path(year)
    when "calendar"
      opens = [Date.new(year.to_i, (month || 1).to_i), @first_month].compact.max
      entries_calendar_path(day: opens.strftime("%Y-%m"))
    else group_entries_path(*[year, month].compact)
    end
  end

  # Whether that's the year or month showing. On Calendar it's the year when the month showing has no
  # entries, as only months with some are listed.
  def journal_year_showing?(year, month = nil)
    month_showing = action_name == "calendar" ? calendar_month_with_entries : params[:subgroup].presence
    year == year_showing && month == month_showing
  end

  # Entries, from Calendar: those of the month showing or, if it has none, of its year. From this month
  # it's all of them, as it is from a year without any.
  def entries_from_calendar_path
    return entries_path if @month == @user_today.beginning_of_month || !@entries_by_year.key?(year_showing)

    group_entries_path(*[year_showing, calendar_month_with_entries].compact)
  end

  # Calendar's month as "03", if it has entries.
  def calendar_month_with_entries
    @month.strftime("%m") if @entries_by_month.key?(@month.month)
  end

  # [label, path, current?] for each page under Settings, and Support, which is one of the site's own.
  def settings_links
    security = controller_path == "email_changes" || (controller_path == "registrations" && action_name.in?(%w[security delete_account]))
    [
      ["Settings", edit_user_registration_path, controller_path == "registrations" && !security],
      ["Templates", entry_templates_path, controller_path == "entry_templates"],
      ["Security", security_path, security],
      ["Import", import_path, controller_path == "import"],
      ["Export", export_entries_path, controller_path == "exports"],
      ["Support", support_path, false]
    ]
  end

  # The parts of the Settings page itself (devise/registrations/edit), by id once parameterized.
  def settings_parts
    ["Plan", "Posting address", "Email schedule", ("Past entry filters" if past_entry_filters?),
     ("Tag dates" if current_user.is_pro?), "Profile", "Updates"].compact
  end

  # Settings has its Past entry filters card once one of these applies to the journal.
  def past_entry_filters?
    past_words_filter? || past_year_filter?
  end

  # Words to leave out: once there are a few entries for a past one to be picked from.
  def past_words_filter?
    return @past_words_filter if defined?(@past_words_filter)

    @past_words_filter = current_user.entries.count > 5
  end

  # Only the past year: for a journal that goes back further.
  def past_year_filter?
    return @past_year_filter if defined?(@past_year_filter)

    @past_year_filter = current_user.is_pro? && current_user.entries.exists?(date: ...1.year.ago)
  end

  # [label, path, current?] for each admin page, in the menu and on the pages themselves.
  def admin_links
    [
      ["Closing", admin_closing_path, controller_name == "admin" && action_name.in?(%w[closing announce_closing])],
      ["Inspirations", inspirations_path, controller_name == "inspirations"],
      ["Notices", admin_notices_path, controller_name == "admin" && action_name.in?(%w[notices preview_notice create_notice])],
      ["OAuth apps", admin_oauth_apps_path, controller_name == "admin" && action_name == "oauth_apps"],
      ["Payments", payments_path, controller_name == "payments"],
      ["Stats", admin_stats_path, controller_name == "admin" && action_name == "stats"],
      ["Users", admin_users_path, controller_name == "admin" && action_name == "users"]
    ]
  end
end
