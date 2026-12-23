# frozen_string_literal: true

require "rails_helper"

RSpec.describe PlainTextImporter do
  include_context "has all objects"

  def import(text)
    Tempfile.create("text") do |file|
      file.binmode
      file.write(text)
      file.close
      described_class.new(user: paid_user, path: file.path).import!
    end
  end

  it "starts an entry at each date on its own line" do
    result = import("\uFEFF2014-10-02\r\n\r\nFirst <b>& best</b>\r\nsecond line\r\n\r\nOn 2014-10-03 I leave\r\n\r\n## 2014-10-03\r\n\r\nNext day")

    expect(result.to_h).to eq(imported: 2, skipped: [], errors: [])
    first = paid_user.existing_entry("2014-10-02")
    expect(first.body).to eq("<p>First &lt;b&gt;&amp; best&lt;/b&gt;\n<br />second line</p>\n\n<p>On 2014-10-03 I leave</p>")
    expect(first.inspiration.category).to eq("Plain text")
    expect(paid_user.existing_entry("2014-10-03").body).to eq("<p>Next day</p>")
  end

  it "joins entries that share a day and adds nothing the second time" do
    text = "2014-10-02\n\nMorning\n\n2014-10-02\n\nNight"

    expect(import(text).imported).to eq(1)
    expect(paid_user.existing_entry("2014-10-02").body).to eq("<p>Morning</p><hr><p>Night</p>")
    expect(import(text).to_h).to eq(imported: 0, skipped: ["Entry already exists for 2014-10-02"], errors: [])
  end

  it "reports what it can't place" do
    result = import("My journal\n2014-02-31\n\nNo such day\n\n2014-03-01\n\n2014-03-02\n\nReal")

    expect(result.imported).to eq(1)
    expect(result.errors).to eq(["Text before the first date was left out", "2014-02-31 isn't a real date"])
    expect(result.skipped).to eq(["Empty entry for 2014-03-01"])
  end

  it "says so when there are no dates" do
    expect { import("Dear diary") }.to raise_error(ArgumentError, /No dates found/)
  end
end
