# frozen_string_literal: true

# An account's entry templates: headings or questions an entry can start from, kept in the
# account's app settings (User#app_settings_hash) so the app and the web share them.
#
# They come with PRO. A Free account's are kept but not offered (usable), so they're back if it goes
# PRO. The API still reads and saves them on Free: apps already out offer them there, and would lose
# what's written on the phone if the account refused or hid it.
#
# - "entry_templates": the list, in the writer's order, each { id, name, runs, library }. runs
#   are formatted text as the app's editor types it ({ text, bold, italic, underline }); library
#   is the key of the EntryTemplateLibrary item it was added from, if any. nil: never set.
# - "entry_template": the first template's runs, kept in step for app builds that know only one
#   template. Such a build changing it changes the first template.
# - "reminder_template_id": the template the email reminder offers to start from, if any.
class EntryTemplates
  # How many can be added in the app or on the web; the account takes a few more, so a phone's
  # list merged with ones added elsewhere is never cut.
  MAX_ADDED = 20
  MAX_TEMPLATES = 30
  MAX_NAME = 60
  MAX_RUNS = 500
  MAX_CHARACTERS = 10_000
  # All of them together: they're read with the account on every request.
  MAX_TOTAL_CHARACTERS = 50_000
  RUN_FORMATS = %w[bold italic underline].freeze
  ID_FORMAT = /\A[A-Za-z0-9_-]{1,64}\z/
  # The name a template gets when an older build made it (one template, no name).
  DEFAULT_NAME = "My Template"
  LEGACY_ID = "template"

  # The list as stored, or one made from the single template an older build saved.
  def self.list(settings)
    stored = settings["entry_templates"]
    return stored if stored.is_a?(Array)

    runs = settings["entry_template"]
    return nil if runs.nil?
    return [] if runs.blank?

    [{ "id" => LEGACY_ID, "name" => DEFAULT_NAME, "runs" => runs, "library" => nil }]
  end

  # The ones the writer can use: none on a Free account.
  def self.usable(user)
    user.is_pro? ? list(user.app_settings_hash) || [] : []
  end

  # Saves the list and keeps the single-template copy for older builds in step.
  def self.store(settings, templates)
    settings["entry_templates"] = templates
    settings["entry_template"] = templates.first&.fetch("runs") || []
    reminder = settings["reminder_template_id"]
    settings.delete("reminder_template_id") if reminder && templates.none? { |template| template["id"] == reminder }
    settings
  end

  # An older build saved its one template: that's the first template now (a new one when
  # there were none). Emptied, the first one is kept with no words rather than removed, so a
  # retried save can't remove the next one too; the app and the web skip a template with none.
  def self.store_single(settings, runs)
    templates = (list(settings) || []).map(&:dup)
    if runs.empty? && templates.size <= 1
      templates = []
    elsif templates.empty?
      templates << { "id" => LEGACY_ID, "name" => DEFAULT_NAME, "runs" => runs, "library" => nil }
    else
      templates[0]["runs"] = runs
    end
    # (nil, and nothing changed, when that takes the list past the total.)
    return nil if characters(templates) > MAX_TOTAL_CHARACTERS

    store(settings, templates)
  end

  def self.reminder_template(user)
    id = user.app_settings_hash["reminder_template_id"]
    id && usable(user).find { |template| template["id"] == id }
  end

  # The templates sent by the app or the web form, cleaned; nil when they aren't templates.
  def self.clean_list(value)
    templates = map_all(value, MAX_TEMPLATES) { |template| clean(template) }
    return nil unless templates && templates.map { |template| template["id"] }.uniq.size == templates.size

    templates if characters(templates) <= MAX_TOTAL_CHARACTERS
  end

  def self.clean(template)
    return nil unless template

    id = template["id"].to_s
    runs = clean_runs(template["runs"])
    return nil unless id.match?(ID_FORMAT) && runs

    library = template["library"].presence&.to_s
    library = nil unless library && EntryTemplateLibrary.find(library)
    { "id" => id, "name" => clean_name(template["name"]), "runs" => runs, "library" => library }
  end

  def self.clean_name(name)
    name.to_s.gsub(/[[:cntrl:]]/, " ").squish.first(MAX_NAME).presence || "Untitled"
  end

  # The runs as the app keeps them, with only the keys it uses; nil when they aren't runs, or
  # there are too many of them.
  def self.clean_runs(value)
    return [] if value.nil?

    runs = map_all(value, MAX_RUNS) { |run| clean_run(run) }
    runs if runs && runs.sum { |run| run["text"].length } <= MAX_CHARACTERS
  end

  def self.clean_run(run)
    return nil unless run && run["text"].is_a?(String)

    RUN_FORMATS.each_with_object({ "text" => run["text"] }) do |format, kept|
      kept[format] = true if ActiveModel::Type::Boolean.new.cast(run[format])
    end
  end

  # Each of at most `limit` items (an array, not a params hash pretending to be one) through
  # the block; nil when it isn't such an array or the block refuses any of them.
  def self.map_all(value, limit)
    return nil unless value.is_a?(Array) && value.size <= limit

    mapped = value.map { |item| yield plain_hash(item) }
    mapped unless mapped.any?(&:nil?)
  end

  def self.plain_hash(value)
    value = value.to_unsafe_h if value.respond_to?(:to_unsafe_h)
    value.is_a?(Hash) ? value : nil
  end

  def self.characters(templates)
    templates.sum { |template| template["runs"].sum { |run| run["text"].length } }
  end

  def self.new_id
    SecureRandom.alphanumeric(12)
  end

  # Plain text, for email.
  def self.plain_text(runs)
    runs.map { |run| run["text"] }.join
  end

  # HTML for the web editor (Summernote): one <p> a line, an empty line as <p><br></p>.
  def self.to_html(runs)
    lines(runs).map do |line|
      line.empty? ? "<p><br></p>" : "<p>#{line.map { |run| run_html(run) }.join}</p>"
    end.join
  end

  # The runs split into lines, each a list of runs with no newline in them.
  def self.lines(runs)
    runs.each_with_object([[]]) do |run, lines|
      run["text"].split("\n", -1).each_with_index do |piece, index|
        lines << [] if index.positive?
        lines.last << run.merge("text" => piece) unless piece.empty?
      end
    end
  end

  def self.run_html(run)
    html = ERB::Util.html_escape(run["text"]).to_s
    html = "<u>#{html}</u>" if run["underline"]
    html = "<i>#{html}</i>" if run["italic"]
    html = "<b>#{html}</b>" if run["bold"]
    html
  end

  BLOCK_TAGS = %w[p div li h1 h2 h3 h4 h5 h6 blockquote].freeze
  FORMAT_TAGS = { "b" => "bold", "strong" => "bold", "i" => "italic", "em" => "italic", "u" => "underline" }.freeze

  # The web editor's HTML as runs: bold, italic and underline kept, everything else as text.
  def self.from_html(html)
    runs = []
    HtmlReader.new(runs).read(Nokogiri::HTML5.fragment(html.to_s), {})
    runs
  end

  # Walks the editor's HTML, adding a run for each stretch of text with the same formatting.
  class HtmlReader
    def initialize(runs)
      @runs = runs
      @started = false
    end

    def read(node, formats)
      node.children.each do |child|
        if child.text?
          text = child.text.tr("\u00a0", " ").gsub(/[\r\n]+/, " ")
          append(text, formats) unless text.empty?
        elsif child.element?
          element(child, formats)
        end
      end
    end

    private

    def element(child, formats)
      name = child.name.downcase
      return line_break(child) if name == "br"

      if BLOCK_TAGS.include?(name)
        append("\n", {}) if @started
        @started = true
      end
      format = FORMAT_TAGS[name]
      read(child, format ? formats.merge(format => true) : formats)
    end

    # A <br> alone in its paragraph is the editor's empty line, which the paragraph already is.
    def line_break(child)
      parent = child.parent
      append("\n", {}) unless parent && BLOCK_TAGS.include?(parent.name) && parent.children.one?
    end

    def append(text, formats)
      last = @runs.last
      if last && last.except("text") == formats
        last["text"] += text
      else
        @runs << { "text" => text }.merge(formats)
      end
    end
  end
end
