# frozen_string_literal: true

# Ready-made entry templates anyone can add to their own list (config/entry_template_library.yml):
# Settings → Entry Templates → Library in the app (GET /api/v1/entry_template_library) and on
# the web (/settings/templates). Adding one copies it into the account (EntryTemplates), so a
# change to the library never rewrites someone's copy.
class EntryTemplateLibrary
  Item = Data.define(:key, :name, :credit, :blurb, :runs) do
    def as_json(*)
      { key: key, name: name, credit: credit, blurb: blurb, runs: runs }
    end
  end

  PATH = Rails.root.join("config/entry_template_library.yml")

  def self.all
    @all ||= YAML.safe_load_file(PATH).map do |item|
      Item.new(key: item.fetch("key"), name: item.fetch("name"), credit: item["credit"], blurb: item.fetch("blurb"),
               runs: runs_from_body(item.fetch("body")))
    end.freeze
  end

  def self.find(key)
    all.find { |item| item.key == key }
  end

  # "**Heading**" lines are bold, other lines plain, an empty line is room to write: two empty
  # lines in the template, so what's written there doesn't run into the next heading. The runs
  # are what the app's editor types: one text run per stretch of formatting, newlines included.
  def self.runs_from_body(body)
    lines = body.to_s.sub(/\n+\z/, "").split("\n", -1).flat_map { |line| line.empty? ? ["", ""] : [line] }
    # Ending in that room too, so the last heading has it as well.
    lines += ["", "", ""]
    last = lines.size - 1
    runs = lines.each_with_index.flat_map { |line, index| line_runs(line, index < last ? "\n" : "") }
    join_plain(runs.reject { |run| run["text"].empty? })
  end

  # Plain stretches side by side become one run.
  def self.join_plain(runs)
    runs.chunk_while { |a, b| !a["bold"] && !b["bold"] }.map do |group|
      group.size == 1 ? group.first : { "text" => group.sum("") { |run| run["text"] } }
    end
  end

  def self.line_runs(line, ending)
    heading = line[/\A\*\*(.+)\*\*\z/, 1]
    heading ? [{ "text" => heading, "bold" => true }, { "text" => ending }] : [{ "text" => line + ending }]
  end
end
