# frozen_string_literal: true

# Imports Diarium's JSON export: a list of entries like
#
#   {"date": "2022-04-13T10:15:00", "heading": "Trip", "html": "<p>…</p>",
#    "tags": ["family"], "rating": 4, "weather": "23°C, Partly cloudy."}
#
# or, when it was exported as separate files, a ZIP of single entries. The
# heading becomes a bold first line and the tags become hashtags. Ratings,
# weather, people and places have no home in Dabble Me and are left out, and
# the JSON doesn't hold Diarium's attachments.
class DiariumImporter < JsonImporter
  SOURCE = "Diarium"

  BODY_KEYS = %w[html text].freeze

  private

  def list
    items = read_files(%w[.json]).flat_map do |text|
      data = parse_json(text)
      data.is_a?(Hash) ? [data] : data
    end
    raise ArgumentError, "No Diarium entries found" unless items.any? { |item| item.is_a?(Hash) && item.key?("date") }

    items
  end

  def item_html(item)
    heading = plain(item["heading"])
    body = to_html(item.values_at(*BODY_KEYS).compact_blank.first.to_s)
    [("<p><strong>#{heading}</strong></p>" if heading.present?), body, hashtags(item["tags"])].compact_blank.join
  end

  # Text with its markup removed, escaped for HTML.
  def plain(html)
    ActionController::Base.helpers.strip_tags(html.to_s).to_s.squish
  end

  # "Road trip" becomes #RoadTrip, since a hashtag ends at the first space.
  def hashtags(tags)
    names = Array(tags).grep(String).filter_map do |tag|
      words = tag.delete_prefix("#").scan(/[[:alnum:]_]+/)
      words.many? ? words.map(&:upcase_first).join : words.first
    end
    "<p>#{names.uniq.map { |name| "##{name}" }.join(' ')}</p>" if names.any?
  end
end
