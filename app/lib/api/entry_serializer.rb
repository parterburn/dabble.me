# frozen_string_literal: true

module Api
  # JSON shape for /api/v1 entries (iOS app). Bodies are sent as text (light Markdown
  # from Entry#text_body) so the client never has to render stored HTML.
  class EntrySerializer
    EXCERPT_LENGTH = 280
    PREVIEW_LENGTH = 1500

    def self.summary(entry)
      new(entry).summary
    end

    def self.full(entry)
      new(entry).full
    end

    # Several entries in full, for the app to keep for reading offline. `around` has the nearest
    # entry before and after them, if any: with those, none has to look up its own neighbours.
    def self.full_list(entries, around: [])
      by_date = (entries + around.compact).sort_by(&:date)
      entries.map do |entry|
        index = by_date.index(entry)
        new(entry, neighbours: [index.zero? ? nil : by_date[index - 1], by_date[index + 1]]).full
      end
    end

    # Says which words the entry has, without saying them: the app sends it back with an edit, so
    # one that started from older words can't save over newer ones (`base_version`).
    def self.body_version(entry)
      Digest::SHA256.hexdigest("#{entry.id}:#{entry.body}").first(32)
    end

    def initialize(entry, neighbours: nil)
      @entry = entry
      @neighbours = neighbours
    end

    def summary
      {
        id: entry.id,
        date: entry.date.to_date.iso8601,
        excerpt: plain_excerpt,
        # The text for long-press previews (light Markdown, capped), so the app can show the whole
        # entry right away: iOS sizes a preview once, before anything could load.
        preview_text: display_text(entry.text_body).truncate(PREVIEW_LENGTH, separator: ' '),
        # Whether preview_text was cut short (it backs up to a word, so its length doesn't say):
        # the app loads the rest when the row is expanded.
        preview_truncated: display_text(entry.text_body).length > PREVIEW_LENGTH,
        image_url: entry.display_image_url,
        image_processing: entry.uploading_image?,
        hashtags: entry.hashtags || [],
        # For the app's year in review (the whole entry's words, where preview_text is capped).
        word_count: entry.word_count.to_i,
        # Hashtags with a date set on dabble.me (birthdays, anniversaries), and how long it had
        # been on this entry's day, worded like the web's tag tooltip. The timeline shows these.
        dated_hashtags: dated_hashtags,
        # Spotify songs found in the entry, for previews and expanded timeline rows.
        songs: songs,
        updated_at: entry.updated_at.iso8601
      }
    end

    def full
      exact = EntryDocument.from_html(entry.body)
      simplified = exact ? nil : EntryDocument.simplified_from_html(entry.body)
      previous_entry, next_entry = @neighbours || [entry.previous, entry.next]
      summary.merge(
        body_version: self.class.body_version(entry),
        body_text: display_text(entry.text_body),
        # Structured, editable copy of the body (see EntryDocument). When the body has formatting
        # the document can't hold, it's a simplified copy and `document_simplified` says so:
        # saving it from the app rewrites the entry without that formatting.
        document: exact || simplified || [],
        document_simplified: simplified.present?,
        # Neighbouring entries by date, for moving between days in the app.
        previous_entry: neighbour(previous_entry),
        next_entry: neighbour(next_entry),
        web_url: Mcp::Tools::Helpers.entry_public_url(entry)
      )
    end

    private

    attr_reader :entry

    # Not text_body: that's Markdown, so it would show "**bold**" markers in the timeline.
    def plain_excerpt
      entry.plain_text.truncate(EXCERPT_LENGTH, separator: ' ')
    end

    # Entry#text_body is Markdown from ReverseMarkdown, which turns email blank lines
    # (<div><br></div>) into "  \n\n" sequences. Trim line ends and collapse blank-line runs
    # so the app shows one blank line between paragraphs, like the web. A list item whose text
    # is in its own <div> or <p> comes out as a bare "1." above it, and a list inside it after
    # a blank line: the text goes back beside its marker, and the inner list right under it.
    def display_text(text)
      text.to_s.gsub(/[ \t]+$/, '')
          .gsub(/^([ \t]*(?:\d{1,3}\.|[-*+]))\n+(?=\S)/, '\1 ')
          .gsub(/\n{2,}(?=[ \t]+(?:\d+\.|[-*+]) )/, "\n")
          .gsub(/\n{3,}/, "\n\n").strip
    end

    def neighbour(other)
      other && { id: other.id, date: other.date.to_date.iso8601 }
    end

    def dated_hashtags
      tags = entry.hashtags || []
      return [] if tags.empty?

      dates = Hashtag.where(user_id: entry.user_id).where.not(date: nil).to_h { |hashtag| [hashtag.tag.downcase, hashtag.date.to_date] }
      entry_date = entry.date.to_date
      tags.filter_map do |tag|
        date = dates[tag.downcase]
        next unless date

        { tag: tag, date: date.iso8601, age: ApplicationController.helpers.dated_tag_relative_date(date, entry_date) }
      end
    end

    def songs
      Array(entry.songs).filter_map do |song|
        next if song['spotify_id'].blank?

        {
          title: song['title'],
          artists: Array(song['artists']),
          spotify_url: "https://open.spotify.com/track/#{song['spotify_id']}"
        }
      end
    end
  end
end
