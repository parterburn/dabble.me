# frozen_string_literal: true

module Api
  # The iOS app's X-Time-Zone header: the phone's IANA zone name ("America/Denver").
  # Only known tz database names count. They are checked against TZInfo's fixed list before
  # ActiveSupport::TimeZone[] sees them, because that lookup remembers every name it's given
  # (even unknown ones), and a header is anyone's to fill in.
  module DeviceTimeZone
    module_function

    def parse(value)
      name = value.to_s.strip
      return nil if name.empty? || name.length > 64 || !identifiers.include?(name)

      ActiveSupport::TimeZone[name]
    end

    def identifiers
      @identifiers ||= TZInfo::Timezone.all_identifiers.to_set.freeze
    end
  end
end
