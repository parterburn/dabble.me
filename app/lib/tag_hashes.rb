# Which #tags in an entry read better without their #.
#
# In a sentence a tag is one of its words: "Silas got a typewriter". One tacked on after the words,
# or on a line of its own, isn't, and keeps the #: "Long day. work familytrip" would look like a
# typo. When it's hard to tell, the # stays.
class TagHashes
  # Elements that start a new line.
  LINE_BREAKS = %w[address article blockquote br dd div dl dt h1 h2 h3 h4 h5 h6 hr li ol p pre section table td th tr ul].freeze

  # A last word that needs one after it, so a tag there is in the sentence ("Dinner with #Leo") even
  # when no period ends it.
  UNFINISHED = /(?:\A|[^[:alnum:]])(?:a|an|and|at|by|for|from|in|my|of|on|or|our|the|to|with|&)\s*\z/i

  # Nothing more to read on the line. An emoji can follow the tags.
  NOTHING_MORE = /\A[^[:alnum:]\p{P}]*\z/

  # After "Long day.", a tag is tacked on even with a period of its own.
  SENTENCE_END = /[.!?…]\s*\z/
  NO_MORE_WORDS = /\A[^[:alnum:]]*\z/

  Tag = Struct.new(:line, :from, :to)

  # For each tag in an entry's parsed HTML, in the order Entry.each_hashtag_node finds them, whether
  # to show it without the #.
  def self.drop(fragment)
    new(fragment).drop
  end

  def initialize(fragment)
    @matches = {}.compare_by_identity
    Entry.each_hashtag_node(fragment) { |node, matches| @matches[node] = matches }
    @lines = [+""]
    @tags = []
    read(fragment)
  end

  def drop
    # Tags with only spaces or commas between them stand or fall together.
    runs = @tags.slice_when { |tag, after| !tag.line.equal?(after.line) || tag.line[tag.to...after.from].match?(/[^ ,]/) }
    runs.flat_map do |run|
      in_sentence = in_sentence?(run)
      run.map { |tag| in_sentence && !tag.line[0...tag.from].match?(/[[:alnum:]_#]\z/) } # not "C#sharp"
    end
  end

  private

  # The entry's words, a line at a time, and where on it each tag is. A tag can be in a node of its
  # own (in bold, say), with the rest of its sentence in others.
  def read(node)
    if node.text?
      line = @lines.last
      @matches[node]&.each { |match| @tags << Tag.new(line, line.length + match.begin(0), line.length + match.end(0)) }
      line << node.content.gsub(/[[:space:]]/, " ")
    else
      breaks = LINE_BREAKS.include?(node.name)
      @lines << +"" if breaks
      node.children.each { |child| read(child) }
      @lines << +"" if breaks
    end
  end

  def in_sentence?(run)
    line = run.first.line
    return false if run.each_cons(2).any? { |tag, after| line[tag.to...after.from].blank? } # "#work #familytrip"

    before = line[0...run.first.from]
    after = line[run.last.to..]
    return false if after.match?(NO_MORE_WORDS) && before.match?(SENTENCE_END)

    !after.match?(NOTHING_MORE) || before.match?(UNFINISHED)
  end
end
