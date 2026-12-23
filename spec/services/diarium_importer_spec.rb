# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe DiariumImporter do
  include_context "has all objects"

  def import(json)
    Tempfile.create(["diarium", ".json"]) do |file|
      file.write(json.is_a?(String) ? json : json.to_json)
      file.close
      described_class.new(user: paid_user, path: file.path).import!
    end
  end

  it "imports the heading, formatted writing and tags" do
    trip = {
      date: "2022-04-13T23:15:00", heading: "<b>Trip</b> &amp; back", html: "<p>To the <strong>lake</strong><script>x()</script></p>",
      rating: 4, tags: ["family", "road trip", "#2022"], people: ["Bob"], weather: "23°C, Partly cloudy."
    }
    result = import([trip])

    expect(result.to_h).to eq(imported: 1, skipped: [], errors: [])
    entry = paid_user.existing_entry("2022-04-13")
    expect(entry.inspiration.category).to eq("Diarium")
    expect(entry.body).to start_with("<p><strong>Trip &amp; back</strong></p><p>To the <strong>lake</strong>")
    expect(entry.body).to end_with("<p>#family #RoadTrip #2022</p>")
    expect(entry.body).not_to match(/<script|Bob|cloudy/)
  end

  it "imports a heading or tags with no writing" do
    import([{ date: "2022-04-13", heading: "Just this", html: "" }, { date: "2022-04-14", tags: [nil, "🎉", "quiet"] }])

    expect(paid_user.existing_entry("2022-04-13").body).to eq("<p><strong>Just this</strong></p>")
    expect(paid_user.existing_entry("2022-04-14").body).to eq("<p>#quiet</p>")
  end

  it "imports a ZIP of single entries" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "Diarium.zip")
      Zip::File.open(path, create: true) do |zip|
        {
          "a/2022.json" => { date: "2022-04-13", html: "One" }.to_json,
          "b/2022.json" => { date: "2022-04-14", html: "Two" }.to_json,
          "__MACOSX/a/._2022.json" => "junk", "photo.jpg" => "junk"
        }.each { |name, content| zip.get_output_stream(name) { |f| f.write(content) } }
      end

      result = described_class.new(user: paid_user, path: path).import!

      expect(result.to_h).to eq(imported: 2, skipped: [], errors: [])
      expect(paid_user.existing_entry("2022-04-14").body).to eq("<p>Two</p>")
    end
  end

  it "explains a file that isn't from Diarium" do
    [[], { a: 1 }, ["x"], 3].each do |json|
      expect { import(json) }.to raise_error(ArgumentError, "No Diarium entries found")
    end
    expect { import("nope") }.to raise_error(ArgumentError, "The file isn't valid JSON")
  end
end
