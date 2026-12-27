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

  # Whether a page ends with the site's own links (shared/_footer). Signed in, only Settings does.
  def footer?
    !user_signed_in? || (controller_path == "registrations" && !action_name.in?(%w[security delete_account]))
  end

  # The Journal's list of entries: all of them, or a year's or a month's. (Photos is a group of them too.)
  def entries_list?
    action_name == "index" && params[:group] != "photos"
  end

  # [label, path, current?] for each page under Journal.
  def journal_links
    [
      ["Entries", entries_path, entries_list?],
      ["Photos", group_entries_path("photos"), action_name == "index" && !entries_list?],
      ["Songs", spotify_path, action_name == "spotify"],
      ["Stats", rewind_path(@user_today.year), action_name == "review"],
      ["Calendar", entries_calendar_path, action_name == "calendar"]
    ]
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
    parts = ["Plan", "Posting address", "Email schedule", "Past entries", "Tag dates", "Profile", "Updates"]
    current_user.is_pro? ? parts : parts - ["Tag dates"]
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
