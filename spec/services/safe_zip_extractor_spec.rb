# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe SafeZipExtractor do
  let(:workdir) { Dir.mktmpdir("safe_zip_extractor_spec") }
  let(:dest_dir) { File.join(workdir, "out").tap { |dir| FileUtils.mkdir_p(dir) } }

  after { FileUtils.rm_rf(workdir) }

  def build_zip(files)
    path = File.join(workdir, "upload_#{SecureRandom.hex(4)}.zip")
    Zip::File.open(path, create: true) do |zip|
      files.each do |name, bytes|
        zip.get_output_stream(name) { |f| f.write(bytes) }
      end
    end
    path
  end

  def extract(zip, **limits)
    described_class.new(zip, **limits).extract(to: dest_dir) do |entry|
      File.join(dest_dir, entry.name)
    end
  end

  it "writes the files the block names and returns their paths" do
    zip = build_zip("Journal.json" => "{}", "photos/a.jpg" => "jpeg")

    written = extract(zip)

    expect(written).to contain_exactly(File.join(dest_dir, "Journal.json"), File.join(dest_dir, "photos/a.jpg"))
    expect(File.read(File.join(dest_dir, "photos/a.jpg"))).to eq("jpeg")
  end

  it "skips entries the block returns nil for" do
    zip = build_zip("keep.txt" => "a", "__MACOSX/skip.txt" => "b")

    written = described_class.new(zip).extract(to: dest_dir) do |entry|
      File.join(dest_dir, entry.name) unless entry.name.start_with?("__MACOSX/")
    end

    expect(written).to eq([File.join(dest_dir, "keep.txt")])
  end

  it "skips destinations outside the target directory" do
    zip = build_zip("note.txt" => "a")

    written = described_class.new(zip).extract(to: dest_dir) { File.join(workdir, "escaped.txt") }

    expect(written).to be_empty
    expect(File.exist?(File.join(workdir, "escaped.txt"))).to eq(false)
  end

  it "raises when the ZIP has too many entries" do
    zip = build_zip("a.txt" => "a", "b.txt" => "b", "c.txt" => "c")

    expect { extract(zip, max_entries: 2) }
      .to raise_error(described_class::LimitExceeded, /more than 2 files/)
    expect(Dir.children(dest_dir)).to be_empty
  end

  it "raises when one entry inflates past the per-file limit, and removes the partial file" do
    zip = build_zip("big.json" => "0" * 10_000)

    expect { extract(zip, max_entry_bytes: 1_000) }
      .to raise_error(described_class::LimitExceeded, /big\.json is larger than/)
    expect(File.exist?(File.join(dest_dir, "big.json"))).to eq(false)
  end

  it "raises when all entries together inflate past the total limit" do
    zip = build_zip("a.txt" => "0" * 600, "b.txt" => "0" * 600)

    expect { extract(zip, max_total_bytes: 1_000) }
      .to raise_error(described_class::LimitExceeded, /ZIP is larger than/)
    expect(File.exist?(File.join(dest_dir, "b.txt"))).to eq(false)
  end

  it "scales the default total limit with the upload size" do
    zip = build_zip("a.txt" => "a")
    stub_const("SafeZipExtractor::MIN_TOTAL_BYTES", 10)

    expect(described_class.total_limit_for(zip)).to eq(File.size(zip) * described_class::TOTAL_BYTES_PER_UPLOAD_BYTE)

    stub_const("SafeZipExtractor::MIN_TOTAL_BYTES", 1.gigabyte)
    expect(described_class.total_limit_for(zip)).to eq(1.gigabyte)
  end

  it "uses the scaled limit when no total limit is given" do
    zip = build_zip("big.txt" => "0" * 10_000)
    stub_const("SafeZipExtractor::MIN_TOTAL_BYTES", 1_000)

    expect { extract(zip) }.to raise_error(described_class::LimitExceeded, /ZIP is larger than/)
  end

  it "counts the bytes it writes, not the size the ZIP header claims" do
    zip = build_zip("big.json" => "0" * 10_000)
    allow_any_instance_of(Zip::Entry).to receive(:size).and_return(1)

    expect { extract(zip, max_entry_bytes: 1_000) }
      .to raise_error(described_class::LimitExceeded, /big\.json is larger than/)
  end
end
