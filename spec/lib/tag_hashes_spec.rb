require "rails_helper"

RSpec.describe TagHashes, type: :helper do
  # The entry's words as they're read, with the # gone from the tags that lose it.
  def read(html)
    Entry.html_fragment(helper.link_hashtags(html)).text
  end

  it "drops the # of a tag in a sentence" do
    expect(read("<p>#Silas got a typewriter. #Leo got all he wanted.</p>")).to eq("Silas got a typewriter. Leo got all he wanted.")
    expect(read("<p>Eggs with #Leo, then #Leo's nap (and #coffee).</p>")).to eq("Eggs with Leo, then Leo's nap (and coffee).")
    expect(read("<p>#Silas, #Max and #Leo ran!</p>")).to eq("Silas, Max and Leo ran!")
  end

  it "keeps it on tags after the words, or on a line of their own" do
    ["Long day. #work #familytrip", "Long day #work", "Long day. #work, #familytrip", "Long day. #work.", "Long day. #family ❤️", "#work"].each do |line|
      expect(read("<p>#{line}</p>")).to eq(line)
      expect(read("#{line}<br>More words.")).to eq("#{line}More words.")
      expect(read("<div>#{line}&nbsp;</div><p>More words.</p>")).to eq("#{line}\u00A0More words.")
    end
  end

  it "keeps it on tags side by side, and in the middle of a word" do
    expect(read("<p>#work #family Long day.</p>")).to eq("#work #family Long day.")
    expect(read("<p>Wrote some C#sharp today.</p>")).to eq("Wrote some C#sharp today.")
  end

  it "drops it where the words before need the tag, without a period" do
    expect(read("<p>Dinner with #Leo</p>")).to eq("Dinner with Leo")
    expect(read("<p>Saw #Silas and #Leo</p>")).to eq("Saw Silas and Leo")
  end

  it "reads a sentence through its formatting" do
    expect(read("<p><strong>#Leo</strong> ran.</p>")).to eq("Leo ran.")
    expect(read("<p>Long day. <em>#work</em></p><p>Then home.</p>")).to eq("Long day. #workThen home.")
  end
end
