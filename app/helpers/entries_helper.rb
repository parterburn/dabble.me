module EntriesHelper
  def image_code(entry)
    converted_image_url = entry.display_image_url
    image_tag converted_image_url, data: { src: converted_image_url }, alt: "#{entry.date_format_short}", loading: "lazy"
  end

  # A small square-friendly version of an entry's photo for grids. Cloudflare
  # resizes it on the way through, so a page of thumbnails isn't a page of
  # full-size photos.
  def photo_thumbnail(entry, alt: entry.date_format_short)
    url = entry.display_image_url.to_s.sub(%r{/cdn-cgi/image/[^/]+/}, "/cdn-cgi/image/width=480,height=480,fit=cover,quality=80/")
    image_tag url, alt: alt, loading: "lazy"
  end

  # For a form that keeps unsaved writing in the browser (drafts.js): which entry it's writing, and
  # the key only its writer's pages have. An edit also has the saved words' fingerprint, so a draft
  # of older ones isn't put back, and whether the page shows words that didn't save.
  def draft_data(entry = nil)
    key = DraftKey.for(current_user)
    return { draft: "new", draft_key: key } unless entry

    { draft: "entry-#{entry.id}", draft_key: key, draft_version: Digest::SHA256.hexdigest(entry.body_in_database.to_s).first(16),
      draft_unsaved: entry.has_changes_to_save? || nil }
  end

  def format_body(body)
    return nil unless body.present?

    body = Rinku.auto_link(body, :all, 'target="_blank"')
    # No <img>: an entry's photo lives in entry.image, never in the body. A
    # remote <img> in stored HTML (raw HTML in a plain-text email, or pasted
    # into the editor) would load from someone else's server every time the
    # entry is viewed, like a tracking pixel.
    sanitize body, tags: %w(strong em a div span ul ol li b i br p hr u em blockquote), attributes: %w(href style target)
  end

  # Turns each #tag in an entry's HTML into a link that searches for it, the
  # same tags Entry.hashtags_in finds. Text inside a link and the #fragment of
  # a URL written out in text are left alone.
  def link_hashtags(html)
    return html if html.blank? || !html.include?("#")

    fragment = Entry.html_fragment(html)
    document = fragment.document
    Entry.each_hashtag_node(fragment) do |node, matches|
      text = node.content
      position = 0
      matches.each do |match|
        node.add_previous_sibling(document.create_text_node(text[position...match.begin(0)])) if match.begin(0) > position
        tag = "##{match[1]}"
        node.add_previous_sibling(document.create_element("a", tag, href: search_path(search: { term: tag }), class: "s-entry-hashtag"))
        position = match.end(0)
      end
      node.add_previous_sibling(document.create_text_node(text[position..])) if position < text.length
      node.remove
    end
    fragment.to_html.html_safe
  end

  # An entry's words in the Journal, or nil when it has none: a photo sent on its
  # own can leave an empty paragraph behind.
  def journal_text(entry)
    html = format_body(entry.formatted_body)
    return if html.nil? || Entry.html_fragment(html).content.blank?

    current_user.is_pro? ? link_hashtags(html) : html
  rescue ArgumentError # HTML the parser won't take (see Entry#plain_text): just its words
    entry.plain_text.presence && h(entry.plain_text)
  end

  # Marks what a search looked for (Search#pattern) in an entry's HTML. Only its text: a match
  # can't touch a tag or a link's address.
  def mark_matches(html, pattern)
    return html if html.blank? || pattern.nil?

    fragment = Entry.html_fragment(html)
    fragment.xpath("descendant::text()").each do |node|
      next unless node.content.match?(pattern)

      node.content.split(/(#{pattern})/).each_with_index do |part, index|
        next if part.empty?

        text = node.document.create_text_node(part)
        node.add_previous_sibling(index.odd? ? node.document.create_element("mark").tap { |mark| mark.add_child(text) } : text)
      end
      node.remove
    end
    fragment.to_html.html_safe
  end

  def contribution_calendar_data(entries, year)
    start_date = Date.new(year.to_i, 1, 1)
    end_date = Date.new(year.to_i, 12, 31)

    # Create a set of dates that have entries for O(1) lookup
    entry_dates = entries.pluck(:date).map(&:to_date).to_set

    # Generate calendar data
    dates = []
    date = start_date

    while date <= end_date
      dates << {
        date: date,
        has_entry: entry_dates.include?(date),
        day: date.yday
      }
      date += 1.day
    end

    # Post-process to find streaks
    current_streak = []
    dates.each do |d|
      if d[:has_entry]
        current_streak << d
      else
        if current_streak.any?
          streak_length = current_streak.size
          current_streak.each { |day| day[:streak] = streak_length }
          current_streak = []
        end
        d[:streak] = 0
      end
    end
    # Handle the last streak if year ends with an entry
    if current_streak.any?
      streak_length = current_streak.size
      current_streak.each { |day| day[:streak] = streak_length }
    end

    dates
  end

  # A number in large type, with what it counts under it, for a <dl> (Stats).
  def stat(number, label)
    tag.div(class: "flex min-w-16 flex-1 flex-col-reverse justify-end") do
      tag.dt(label, class: "text-sm font-normal text-subtle") + tag.dd(number, class: "font-serif text-[32px]/tight")
    end
  end
end
