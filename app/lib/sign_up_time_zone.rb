# frozen_string_literal: true

# Starts a new account on its owner's own time zone, so the daily email arrives in their evening
# and "today" is their day. The code page sends the browser's zone (devise/sessions/code) and the
# iOS app the phone's (X-Time-Zone). Without one the column's default stands, Mountain Time.
#
# Both send tz database names ("America/Detroit"). Accounts keep the names on the Settings menu
# ("Eastern Time (US & Canada)"), so this picks the menu's zone for the same place, or else one
# that keeps the same time all year.
module SignUpTimeZone
  module_function

  # On a new account, before its first save.
  def set(user, identifier)
    zone = menu_zone(identifier)
    user.send_timezone = zone.name if zone
  end

  # The app's sign-up requests don't carry the phone's zone, but every signed-in call does. So an
  # account made in the app gets it on its first one (AppSessions), before anyone has had the
  # chance to pick a zone. Later sign-ins, on this phone or another, change nothing.
  def set_from_app(user, identifier)
    return unless user.signed_up_in_app? && user.created_at > 1.hour.ago && user.user_sessions.one?

    set(user, identifier)
    user.update_column(:send_timezone, user.send_timezone) if user.send_timezone_changed?
  end

  def menu_zone(identifier)
    zone = Api::DeviceTimeZone.parse(identifier)
    # "UTC" and "Etc/..." are what a browser hiding its zone reports, so they say nothing.
    return if zone.nil? || !zone.name.include?("/") || zone.name.start_with?("Etc/")

    ActiveSupport::TimeZone.all.min_by { |candidate| distance(zone, candidate) }
  end

  # Smaller is closer, compared left to right.
  def distance(zone, candidate)
    region = zone.name.split("/").first
    # Browsers may use an old name (Asia/Calcutta), so the current one's city counts too.
    cities = [zone.name, zone.tzinfo.canonical_identifier].map { |name| name.split("/").last.tr("_", " ") }
    menu_identifier = candidate.tzinfo.name
    [
      menu_identifier == zone.name ? 0 : 1,
      candidate.tzinfo.canonical_identifier == zone.tzinfo.canonical_identifier ? 0 : 1,
      offset_difference(zone, candidate),
      menu_identifier.start_with?("#{region}/") ? 0 : 1,
      cities.include?(candidate.name) ? 0 : 1,
      candidate.name.include?("(US & Canada)") ? 0 : 1,
      candidate.name
    ]
  end

  # In January and July, so zones that part ways in summer don't match.
  def offset_difference(zone, candidate)
    year = Time.current.year
    [Time.utc(year, 1, 15), Time.utc(year, 7, 15)].sum do |time|
      (time.in_time_zone(zone).utc_offset - time.in_time_zone(candidate).utc_offset).abs
    end
  end
end
