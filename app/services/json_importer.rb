# frozen_string_literal: true

# Imports a JSON list of entries: [{"date": "2014-10-02", "body": "…"}]. The
# list can also sit under an "entries" key, and "text" or "content" can stand
# in for "body". entries.json from a Dabble Me export has this shape, with HTML
# bodies, which keep their formatting.
class JsonImporter < DatedEntriesImporter
  SOURCE = "JSON"

  BODY_KEYS = %w[body text content].freeze
  HTML = %r{</?(?:p|br|div|ul|ol|li|strong|em|b|i|u|blockquote|h[1-6])\b[^>]*>}i
  # What EntriesHelper#format_body shows.
  TAGS = %w[strong em a div span ul ol li b i br p hr u blockquote].freeze

  private

  def entries
    list.each_with_index.filter_map do |item, index|
      date = parse_date(item["date"]) if item.is_a?(Hash)
      if date
        [date, item_html(item)]
      else
        @errors << "Entry #{index + 1} has no date like 2014-10-02"
        nil
      end
    end
  end

  def item_html(item)
    to_html(item.values_at(*BODY_KEYS).compact.first.to_s)
  end

  def list
    data = parse_json(read_file)
    data = data["entries"] if data.is_a?(Hash)
    raise ArgumentError, "The JSON isn't a list of entries" unless data.is_a?(Array)

    data
  end

  def parse_json(text)
    JSON.parse(text)
  rescue JSON::ParserError
    # The parser's error quotes the journal, and a cause is reported to Sentry.
    raise ArgumentError, "The file isn't valid JSON", cause: nil
  end

  def to_html(body)
    return text_to_html(body) unless body.match?(HTML)

    ActionController::Base.helpers.sanitize(body, tags: TAGS, attributes: %w[href]).to_str
  end
end
