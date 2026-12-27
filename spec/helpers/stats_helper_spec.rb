require "rails_helper"

RSpec.describe StatsHelper, type: :helper do
  def titles(words)
    helper.book_shelf(words).map(&:title)
  end

  def progress(words)
    Nokogiri::HTML.fragment(helper.book_progress(words)).text
  end

  it "starts the shelf with the shortest book, and slides along it as the words add up" do
    expect(titles(5_870)).to eq(["The Velveteen Rabbit", "Alice in Wonderland", "The Great Gatsby", "Born a Crime", "The 5 Types of Wealth"])
    expect(titles(90_000).first).to eq("The Great Gatsby")
    expect(titles(1_000_000).last).to eq("War and Peace")
  end

  it "names the book just passed and the one ahead" do
    expect(progress(620)).to eq("First up: The Velveteen Rabbit, 3,300 words away.")
    expect(progress(3_876)).to eq("First up: The Velveteen Rabbit, 1 word away.")
    expect(progress(5_870)).to eq("You've written more than The Velveteen Rabbit. Next up: Alice in Wonderland, 20,600 words away.")
  end

  it "counts in War and Peaces once every book is passed" do
    expect(progress(1_174_574)).to eq("That's 2.0 times as long as War and Peace.")
  end
end
