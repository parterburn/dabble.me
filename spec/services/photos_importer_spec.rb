# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe PhotosImporter do
  include_context "has all objects"
  include_context "with export storage"

  let(:jpeg) { Vips::Image.black(8, 8, bands: 3).copy(interpretation: :srgb).jpegsave_buffer }

  # The uploader keeps its storage connection, so drop it for one that uses the
  # mocked S3, and again so later specs don't inherit that.
  around do |example|
    CarrierWave::Storage::Fog.connection_cache.clear
    example.run
  ensure
    CarrierWave::Storage::Fog.connection_cache.clear
  end

  def import(files)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "photos.zip")
      Zip::File.open(path, create: true) do |zip|
        files.each { |name, bytes| zip.get_output_stream(name) { |f| f.write(bytes) } }
      end
      described_class.new(user: paid_user, path: path).import!
    end
  end

  def write_entry(date)
    paid_user.entries.create!(date: Date.parse(date), body: "<p>That day</p>")
  end

  it "adds photos to entries by the date in the file name" do
    ohlife = write_entry("2014-03-09")
    beach = write_entry("2019-07-04")

    result = import("photos/img_2014-03-09-0.jpg" => jpeg, "2019-07-04 beach.jpg" => jpeg, "notes.txt" => "ignored")

    expect(result.to_h).to eq(imported: 2, skipped: [], errors: [])
    expect([ohlife, beach].map { |entry| entry.reload.image.present? }).to eq([true, true])
    expect(ohlife.body).to eq("<p>That day</p>")
  end

  it "takes a day's first photo and says what it left out" do
    write_entry("2014-03-09")

    result = import("img_2014-03-09-1.jpg" => jpeg, "img_2014-03-09-0.jpg" => jpeg, "img_2014-03-10-0.jpg" => jpeg)

    expect(result.imported).to eq(1)
    expect(result.skipped).to eq(["img_2014-03-09-1.jpg (that day has a photo)", "img_2014-03-10-0.jpg (no entry that day)"])
  end

  it "says so when no file name has a date" do
    expect { import("IMG_1234.jpg" => jpeg) }.to raise_error(ArgumentError, /No photos with a date/)
  end
end
