# frozen_string_literal: true

require "rails_helper"

RSpec.describe JsonImporter do
  include_context "has all objects"

  def import(json)
    Tempfile.create("json") do |file|
      file.write(json.is_a?(String) ? json : json.to_json)
      file.close
      described_class.new(user: paid_user, path: file.path).import!
    end
  end

  it "imports a list of dated entries" do
    result = import([{ date: "2020-01-01", body: "One\n\nTwo <3" }, { date: "2020-01-02T08:00:00Z", text: "Later" }])

    expect(result.to_h).to eq(imported: 2, skipped: [], errors: [])
    expect(paid_user.existing_entry("2020-01-01").body).to eq("<p>One</p>\n\n<p>Two &lt;3</p>")
    expect(paid_user.existing_entry("2020-01-02").body).to eq("<p>Later</p>")
  end

  it "keeps the formatting of a Dabble Me export, without scripts or images" do
    import(entries: [{ date: "2020-01-01", body: "<p>Hi <strong>you</strong><img src=x onerror=alert(1)></p><script>alert(1)</script><a href='javascript:x'>l</a>" }])

    body = paid_user.existing_entry("2020-01-01").body
    expect(body).to start_with("<p>Hi <strong>you</strong></p>")
    expect(body).not_to match(/<script|<img|onerror|javascript:/)
  end

  it "reports entries with no usable date" do
    result = import([{ body: "When?" }, "text", { date: "2020-13-45", body: "x" }, { date: "2020-01-01", body: "Then" }])

    expect(result.imported).to eq(1)
    expect(result.errors).to eq((1..3).map { |n| "Entry #{n} has no date like 2014-10-02" })
  end

  it "explains files it can't read" do
    expect { import("{nope") }.to raise_error(ArgumentError, "The file isn't valid JSON") { |error| expect(error.cause).to be_nil }
    expect { import({ a: 1 }) }.to raise_error(ArgumentError, /isn't a list/)
  end
end
