# frozen_string_literal: true

require "rails_helper"

RSpec.describe ImportUploadStore do
  include_context "with export storage"

  let(:store) { ExportStore.new }

  def uploaded_file(filename:, content_type:, content: "contents")
    file = Tempfile.new("upload")
    file.binmode
    file.write(content)
    file.close
    ActionDispatch::Http::UploadedFile.new(filename: filename, type: content_type, tempfile: file)
  end

  def store_zip(kind: "day_one", content: "PK\x03\x04")
    described_class.store!(uploaded_file: uploaded_file(filename: "Journal.zip", content_type: "application/zip", content: content), kind: kind)
  end

  describe ".store!" do
    it "puts the upload in the private exports storage under a random name" do
      key = store_zip

      expect(key).to match(%r{\Aexports/imports/test/day_one/[0-9a-f-]{36}\.zip\z})
      expect(store.exist?(key)).to eq(true)
    end

    it "does not use the client-supplied filename" do
      upload = uploaded_file(filename: "../../../etc/evil.html.json", content_type: "application/json")

      key = described_class.store!(uploaded_file: upload, kind: "json")

      expect(key).to match(%r{\Aexports/imports/test/json/[0-9a-f-]{36}\.json\z})
    end

    it "rejects files of the wrong type" do
      html = uploaded_file(filename: "xss.html", content_type: "text/html")
      exe = uploaded_file(filename: "photos.exe", content_type: "application/octet-stream")

      expect { described_class.store!(uploaded_file: html, kind: "json") }.to raise_error(described_class::Error, /Only \.json/)
      expect { described_class.store!(uploaded_file: exe, kind: "photos") }.to raise_error(described_class::Error, /Only \.zip/)
      expect { described_class.store!(uploaded_file: exe, kind: "apple_journal") }.to raise_error(described_class::Error, /Only \.zip/)
    end

    it "rejects a form sent without a file" do
      expect { described_class.store!(uploaded_file: nil, kind: "day_one") }.to raise_error(described_class::Error, "No file uploaded")
      expect { described_class.store!(uploaded_file: "text", kind: "day_one") }.to raise_error(described_class::Error, "No file uploaded")
    end

    it "asks the person to try again when storage is down" do
      allow_any_instance_of(ExportStore).to receive(:upload).and_raise(Excon::Error::Socket.new(StandardError.new("down")))

      expect { store_zip }.to raise_error(described_class::Error, /try again/)
    end
  end

  describe ".store_text!" do
    it "stores pasted text as a text file" do
      key = described_class.store_text!("2014-10-02\n\nHi é")

      expect(key).to match(%r{\Aexports/imports/test/text/[0-9a-f-]{36}\.txt\z})
      described_class.open(key) { |path| expect(File.read(path)).to eq("2014-10-02\n\nHi é") }
    end

    it "rejects a blank paste" do
      expect { described_class.store_text!(" ") }.to raise_error(described_class::Error, /Nothing to import/)
    end
  end

  describe ".open" do
    it "yields a local copy, then deletes it and the stored file" do
      key = store_zip(content: "zip bytes")
      local = nil

      described_class.open(key) do |path|
        local = path
        expect(File.binread(path)).to eq("zip bytes")
      end

      expect(File.exist?(local)).to eq(false)
      expect(store.exist?(key)).to eq(false)
    end

    it "deletes the stored file when the import fails" do
      key = store_zip

      expect { described_class.open(key) { raise "broken" } }.to raise_error("broken")
      expect(store.exist?(key)).to eq(false)
    end

    it "keeps the stored file when a deploy stops the job, so the retry can read it" do
      key = store_zip

      expect { described_class.open(key) { raise Interrupt } }.to raise_error(Interrupt)
      expect(store.exist?(key)).to eq(true)
    end

    it "keeps the stored file when storage can't be read, so a retry can" do
      key = store_zip
      allow_any_instance_of(ExportStore).to receive(:download).and_raise(Excon::Error::Timeout.new("read timeout"))

      expect { described_class.open(key) { nil } }.to raise_error(described_class::Unavailable)
      expect(store.exist?(key)).to eq(true)
    end

    it "raises when the stored file is gone" do
      expect { described_class.open("exports/imports/test/day_one/missing.zip") { nil } }.to raise_error(Excon::Error::NotFound)
    end

    it "refuses keys that are not import uploads" do
      expect { described_class.open("exports/1/journal.zip") { nil } }.to raise_error(ArgumentError)
    end
  end
end
