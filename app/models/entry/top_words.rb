# frozen_string_literal: true

class Entry
  # The words used most in some entries (Stats), without Entry::COMMON_WORDS. A long journal is over a
  # million words, so they're counted a thousand entries at a time and never held all at once.
  class TopWords
    WORD = WordsCounted::Tokeniser::TOKEN_REGEXP
    # Formatting that can start or end inside a word ("walk<b>ing</b>"). Any other tag ends one.
    INLINE_TAG = %r{</?(?:a|b|em|i|mark|s|span|strong|sub|sup|u)(?:\s[^<>]*)?>}i
    COMMON = COMMON_WORDS.uniq.freeze

    def initialize(entries)
      @entries = entries
    end

    # [["today", 214], ["coffee", 180]], the most used first.
    def first(limit)
      counts.sort_by { |word, count| [-count, word] }.first(limit)
    end

    private

    def counts
      counts = Hash.new(0)
      @entries.unscope(:order).in_batches(of: 1000) do |batch|
        batch.pluck(:body).each do |body|
          words_in(body.to_s).scan(WORD) { |word| counts[word] += 1 }
        end
      end
      counts.except(*COMMON)
    end

    # Only an entry with an HTML entity ("&nbsp;") needs the parser, which is slow.
    def words_in(body)
      text = body.gsub(INLINE_TAG, "").gsub(/<[^<>]*>/, " ")
      text = Entry.html_fragment(text).content if text.include?("&")
      text.downcase
    end
  end
end
