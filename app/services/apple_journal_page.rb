# frozen_string_literal: true

# Turns one page of an Apple Journal export into the HTML a Dabble Me entry
# holds: the reflection prompt, if there was one, in italics, the title in
# bold, then the writing.
#
# The page's text styles are classes ("span.s3 {font-weight: bold}") defined in
# its own <style>, so bold, italic and underline are read from there. Nothing
# is copied from the page: text is escaped and only the tags below are written.
class AppleJournalPage
  LISTS = %w[ul ol].freeze
  # Prompts Apple adds partway through the writing.
  PROMPT = "followUpPrompt"
  # Zero-width characters, which Apple leaves around attachments.
  INVISIBLE = "\u200B\u2060\uFEFF"
  INLINE = { "b" => "strong", "strong" => "strong", "i" => "em", "em" => "em", "u" => "u" }.freeze
  BLOCKS = (LISTS + %w[p div blockquote li h1 h2 h3 h4 h5 h6]).freeze
  IGNORED = %w[style script template img video audio].freeze
  STYLES = {
    "strong" => /font-weight:\s*(?:bold|[6-9]00)/i,
    "em" => /font-style:\s*(?:italic|oblique)/i,
    "u" => /text-decoration:[^;]*underline/i
  }.freeze

  def initialize(doc)
    @doc = doc
    @styles = class_styles
  end

  def to_html
    [heading(".reflectionPrompt", "em"), heading(".title", "strong"), *body].compact.join
  end

  private

  def heading(selector, tag)
    line(@doc.at_css(selector), tag)
  end

  def line(node, tag)
    text = node&.text.to_s.squish
    "<p><#{tag}>#{escape(text)}</#{tag}></p>" if text.present?
  end

  def body
    @doc.css(".bodyText").flat_map { |node| blocks(node) }
  end

  # The block-level HTML inside a node. Loose text between blocks becomes a
  # paragraph; empty paragraphs, Apple's blank lines, are dropped.
  def blocks(node)
    html = []
    line = +""
    node.children.each do |child|
      if block?(child)
        html << paragraph(line) << block(child)
        line = +""
      else
        line << inline(child)
      end
    end
    (html << paragraph(line)).flatten.compact
  end

  def block?(node)
    node.element? && (BLOCKS.include?(node.name) || node.element_children.any? { |child| block?(child) })
  end

  def block(node)
    if node["class"].to_s.split.include?(PROMPT)
      line(node, "em")
    elsif LISTS.include?(node.name)
      items = node.element_children.map { |item| list_item(item) }.compact_blank
      "<#{node.name}>#{items.join}</#{node.name}>" if items.any?
    elsif node.name == "blockquote"
      quoted = blocks(node)
      "<blockquote>#{quoted.join}</blockquote>" if quoted.any?
    else
      blocks(node)
    end
  end

  def list_item(node)
    return block(node) if LISTS.include?(node.name)

    nested, own = node.children.partition { |child| LISTS.include?(child.name) }
    text = trim(own.map { |child| inline(child) }.join)
    lists = nested.filter_map { |list| block(list) }.join
    "<li>#{text}#{lists}</li>" if text.present? || lists.present?
  end

  def paragraph(html)
    text = trim(html)
    "<p>#{text}</p>" if text.present?
  end

  def inline(node)
    return escape(node.text.delete(INVISIBLE).gsub(/[ \t\r\n]+/, " ")) if node.text?
    return "" if !node.element? || IGNORED.include?(node.name)
    return "<br>" if node.name == "br"

    inner = node.children.map { |child| inline(child) }.join
    inner.gsub("<br>", "").blank? ? inner : styled(node, inner)
  end

  def styled(node, inner)
    tags = [INLINE[node.name], *node["class"].to_s.split.flat_map { |name| @styles.fetch(name, []) }].compact.uniq
    html = tags.reduce(inner) { |text, tag| "<#{tag}>#{text}</#{tag}>" }
    link?(node) ? %(<a href="#{escape(node['href'])}">#{html}</a>) : html
  end

  def link?(node)
    node.name == "a" && node["href"].to_s.match?(%r{\A(?:https?://|mailto:)}i)
  end

  def trim(html)
    html.gsub(/\A(?:<br>|[[:space:]])+|(?:<br>|[[:space:]])+\z/, "")
  end

  # { "s3" => ["strong"] } from "span.s3 {font-weight: bold; …}"
  def class_styles
    css = @doc.css("style").map(&:text).join("\n")
    css.scan(/span\.(\w+)\s*\{([^}]*)\}/).each_with_object({}) do |(name, rules), styles|
      styles[name] = STYLES.select { |_tag, pattern| rules.match?(pattern) }.keys
    end
  end

  def escape(text)
    ERB::Util.html_escape(text).to_str
  end
end
