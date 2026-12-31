# frozen_string_literal: true

# The crisis line shown over a Reflection when the entry suggests its writer may be thinking about
# suicide or hurting themselves (CrisisSupportHelper). config/crisis_support.json holds the
# phrases and the numbers, and the iPhone app is built with the same file.
#
# Never record that an entry matched: no log line, no column, no error report, no count.
module CrisisSupport
  DATA = JSON.parse(Rails.root.join("config/crisis_support.json").read).freeze
  PHRASES = DATA.fetch("phrases").map { |phrase| Regexp.new(phrase, Regexp::IGNORECASE) }.freeze
  DIRECTORY = DATA.fetch("directory")

  Helpline = Struct.new(:countries, :name, :free, :how, :call, :text, :chat, :emergency, :elsewhere, keyword_init: true)
  HELPLINES = DATA.fetch("helplines").map { |line| Helpline.new(**line.except("source").symbolize_keys) }.freeze

  class << self
    # Whether the words have one of the phrases. It misses what's only implied; Claude, writing the
    # reflection, is asked about that (Entry::AiAssistant).
    def suggested_by?(words)
      words = words.to_s.tr("’‘", "''").squish
      PHRASES.any? { |phrase| phrase.match?(words) }
    end

    # The line for the first of these time zones that names a country with one: the browser's, then
    # the account's. Nil elsewhere, where the card links to the directory of every country's.
    def helpline_for(*time_zones)
      zone = time_zones.lazy.filter_map { |name| identifier(name) }.first
      zone && HELPLINES.find { |line| line.countries.any? { |country| zones(country).include?(zone) } }
    end

    private

    # Takes "America/New_York" and Rails' own names ("Eastern Time (US & Canada)").
    def identifier(name)
      name = name.to_s
      TZInfo::Timezone.get(ActiveSupport::TimeZone::MAPPING.fetch(name, name)).canonical_identifier
    rescue TZInfo::InvalidTimezoneIdentifier
      nil
    end

    def zones(country)
      TZInfo::Country.get(country).zones.map(&:canonical_identifier)
    end
  end
end
