# frozen_string_literal: true

require "rails_helper"

RSpec.describe Entry, "#plain_text" do
  def plain_text(body)
    described_class.new(body: body).plain_text
  end

  it "keeps the words and drops the formatting" do
    expect(plain_text('<p>A <strong>loud</strong> <a href="https://example.com">song</a> &amp; a drive</p>')).to eq("A loud song & a drive")
  end

  it "puts a space between blocks and lines" do
    expect(plain_text("Before<p>One</p><p>Two<br>Three</p><ul><li>Four</li><li>Five</li></ul>")).to eq("Before One Two Three Four Five")
  end

  it "keeps everything after a stray <" do
    words = Array.new(450) { |i| "word#{i}" }.join(" ")
    expect(plain_text("<p>I <sigh #{words}</p>")).to eq("I <sigh #{words}")
  end

  it "gives a string for deeply nested HTML" do
    expect(plain_text("#{'<span>' * 500}Deep#{'</span>' * 500}")).to be_a(String)
  end

  it "is empty with no body" do
    expect(plain_text(nil)).to eq("")
  end
end
