# frozen_string_literal: true

require "rails_helper"

RSpec.describe Entry::TopWords do
  let(:user) { FactoryBot.create(:user) }

  def write(*bodies)
    bodies.each_with_index { |body, days| FactoryBot.create(:entry, user: user, date: Date.new(2026, 3, 1) + days, body: body) }
  end

  it "counts the words of every entry, the most used first and then by the alphabet" do
    write("<p>Lake day.</p><p>The lake was cold</p>", "<p>A <b>LAKE</b>&nbsp;swim &amp; a day off</p>")

    expect(described_class.new(user.entries).first(2)).to eq([["lake", 3], ["day", 2]])
  end

  it "keeps a word with formatting inside it whole" do
    write("<p>Walk<strong>ing</strong><br>uphill</p><blockquote>slowly</blockquote>")

    expect(described_class.new(user.entries).first(25)).to eq([["slowly", 1], ["uphill", 1], ["walking", 1]])
  end

  it "leaves out common words, tags and entities" do
    write("<div>The hills &amp; the <span class=\"x\">sea</span>&nbsp;</div>")

    expect(described_class.new(user.entries).first(25)).to eq([["hills", 1], ["sea", 1]])
  end
end
