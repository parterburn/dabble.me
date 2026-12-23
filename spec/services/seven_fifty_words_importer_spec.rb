# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe SevenFiftyWordsImporter do
  include_context "has all objects"

  let(:export) do
    <<~TEXT
      ------ ENTRY ------
      Date:    2012-04-08
      Words:   771
      Minutes: 13

      Slept badly <again>.

      Words: they come slowly.

      ------ ENTRY ------
      Date:    2012-04-09
      Words:   4
      Minutes: 1

      On 2011-01-01 I began.
    TEXT
  end

  def import(text)
    Tempfile.create(["750words", ".txt"]) do |file|
      file.write(text)
      file.close
      described_class.new(user: paid_user, path: file.path).import!
    end
  end

  it "imports each entry's writing on its day, without the counts" do
    result = import(export.gsub("\n", "\r\n"))

    expect(result.to_h).to eq(imported: 2, skipped: [], errors: [])
    entry = paid_user.existing_entry("2012-04-08")
    expect(entry.inspiration.category).to eq("750 Words")
    expect(entry.body).to eq("<p>Slept badly &lt;again&gt;.</p>\n\n<p>Words: they come slowly.</p>")
    expect(paid_user.existing_entry("2012-04-09").body).to eq("<p>On 2011-01-01 I began.</p>")
  end

  it "reads dates in words, and reports entries without one" do
    result = import("------ ENTRY ------\nDate: April 8, 2012\nWords: 1\n\nHi\n------ ENTRY ------\nWords: 1\n\nLost")

    expect(result.to_h).to eq(imported: 1, skipped: [], errors: ["Entry 2 has no date"])
    expect(paid_user.existing_entry("2012-04-08").body).to eq("<p>Hi</p>")
  end

  it "imports a ZIP of several months" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "750.zip")
      Zip::File.open(path, create: true) do |zip|
        zip.get_output_stream("april.txt") { |f| f.write(export) }
        zip.get_output_stream("may.txt") { |f| f.write(export.gsub("2012-04", "2012-05")) }
      end

      expect(described_class.new(user: paid_user, path: path).import!.imported).to eq(4)
    end
  end

  it "explains a file that isn't from 750 Words" do
    expect { import("2012-04-08\n\nHi") }.to raise_error(ArgumentError, "No 750 Words entries found")
  end
end
