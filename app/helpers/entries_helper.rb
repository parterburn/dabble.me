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

  # The start of an entry's words, for a few lines of it (entries/_day_row). A song's address isn't
  # words: one with only that has the song's name, and one with only a photo says so.
  def day_preview(entry)
    text = words_to_read(entry)
    words = text.gsub(%r{https?://open\.spotify\.com/\S+}, "").squish
    return "Photo" if words.blank? && entry.image_stored?

    song = Array(entry.songs).first
    song_name = "#{Array(song['artists']).to_sentence} - #{song['title']}" if song
    (words.presence || song_name || text.presence || "Entry").truncate(200, separator: " ")
  end

  # For a form that keeps unsaved writing in the browser (drafts.js): which entry it's writing, and
  # the key only its writer's pages have. An edit also has the saved words' fingerprint, so a draft
  # of older ones isn't put back, and whether the page shows words that didn't save.
  def draft_data(entry = nil)
    key = DraftKey.for(current_user)
    return { draft: "new", draft_key: key } unless entry

    { draft: "entry-#{entry.id}", draft_key: key, draft_version: entry_version(entry),
      draft_unsaved: entry.has_changes_to_save? || nil }
  end

  # Tells an entry's saved words from what they were earlier.
  def entry_version(entry)
    Digest::SHA256.hexdigest(entry.body_in_database.to_s).first(16)
  end

  # An entry's photo in an email: at most EMAIL_PHOTO_SIZE wide and tall, however wide the
  # window is, and never wider than the screen. Cloudflare sends it at twice that, so it's
  # sharp on phones, and Outlook on Windows, which ignores max-width, gets a smaller one too.
  EMAIL_PHOTO_SIZE = 480

  def email_photo_tag(url)
    side = EMAIL_PHOTO_SIZE * 2
    resized = url.to_s.sub(%r{/cdn-cgi/image/[^/]+/}, "/cdn-cgi/image/width=#{side},height=#{side},fit=scale-down,quality=85/")
    image_tag resized, style: "max-width: 100%; max-height: #{EMAIL_PHOTO_SIZE}px; width: auto; height: auto; border-radius: 4px;"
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
  # a URL written out in text are left alone. A tag in a sentence is shown
  # without its # (TagHashes).
  def link_hashtags(html)
    return html if html.blank? || !html.include?("#")

    fragment = Entry.html_fragment(html)
    document = fragment.document
    drop_hash = TagHashes.drop(fragment)
    Entry.each_hashtag_node(fragment) do |node, matches|
      text = node.content
      position = 0
      matches.each do |match|
        node.add_previous_sibling(document.create_text_node(text[position...match.begin(0)])) if match.begin(0) > position
        tag = "##{match[1]}"
        node.add_previous_sibling(document.create_element("a", drop_hash.shift ? match[1] : tag, href: search_path(search: { term: tag }), class: "s-entry-hashtag"))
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

  # An entry's words on one line, for the start of them in a list, with its #tags as journal_text
  # shows them.
  def words_to_read(entry)
    text = entry.plain_text
    return text unless text.include?("#") && current_user.is_pro?

    Entry.plain_text_in(journal_text(entry))
  end

  # The Songs page has a player for each of an entry's songs under the words, so the address pasted
  # for one adds nothing there. (An album's has no player, so it stays.)
  def without_song_links(html, song_address)
    return html if html.blank? || !html.match?(song_address)

    fragment = Entry.html_fragment(html)
    fragment.css("a").each do |link|
      next unless link.text.strip.match?(/\A#{song_address}\z/)

      line = link.parent
      link.remove
      line.remove if line.element? && line.text.blank? && line.element_children.all? { |child| child.name == "br" }
    end
    fragment.to_html.html_safe
  end

  # Matches the address of any of an entry's songs in its words.
  def song_address(entry)
    ids = entry.songs.map { |song| Regexp.escape(song["spotify_id"].to_s) }
    %r{(?:https?://)?open\.spotify\.com/track/(?:#{ids.join('|')})\b(?:\?[^\s<]*)?}
  end

  # Marks what a search looked for (Search#pattern) in an entry's HTML. Only its text: a match
  # can't touch a tag or a link's address. A search for "#leo" marks a tag shown without its #.
  def mark_matches(html, pattern)
    return html if html.blank? || pattern.nil?

    fragment = Entry.html_fragment(html)
    fragment.xpath("descendant::text()").each do |node|
      hidden_hash = node.parent["class"] == "s-entry-hashtag" && !node.content.start_with?("#")
      content = hidden_hash ? "##{node.content}" : node.content
      next unless content.match?(pattern)

      content.split(/(#{pattern})/).each_with_index do |part, index|
        part = part.delete_prefix("#") if hidden_hash
        next if part.empty?

        text = node.document.create_text_node(part)
        node.add_previous_sibling(index.odd? ? node.document.create_element("mark").tap { |mark| mark.add_child(text) } : text)
      end
      node.remove
    end
    fragment.to_html.html_safe
  end
end
