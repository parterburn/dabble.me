# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe ImportJob, type: :job do
  include_context "has all objects"
  include_context "with export storage"

  let(:upload_key) { "exports/imports/test/ohlife/#{SecureRandom.uuid}.zip" }
  let(:sent_mail) { ActionMailer::Base.deliveries.last }

  before do
    ActionMailer::Base.deliveries.clear
    allow_any_instance_of(ImageUploader).to receive(:cache!)
    allow_any_instance_of(ImageUploader).to receive(:store!)
  end

  def build_zip(files)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "photos.zip")
      Zip::File.open(path, create: true) do |zip|
        files.each do |name, bytes|
          zip.get_output_stream(name) { |f| f.write(bytes) }
        end
      end
      ExportStore.new.upload(upload_key, path)
    end
  end

  it "attaches OhLife photos to entries on the same date, emails the user, and cleans up" do
    paid_user.entries.create!(date: Date.new(2014, 3, 9), body: "<p>That day</p>")
    build_zip("photos/img_2014-03-09-0.jpg" => "jpeg", "notes.txt" => "ignored")

    described_class.perform_now(paid_user.id, upload_key)

    expect(sent_mail.to).to eq([paid_user.email])
    expect(sent_mail.body.to_s).to include("Finished importing 1 photo.")
    expect(ExportStore.new.exist?(upload_key)).to eq(false)
  end

  it "reports photos without a matching entry as errors" do
    build_zip("img_2014-03-10-0.jpg" => "jpeg")

    described_class.perform_now(paid_user.id, upload_key)

    expect(sent_mail.body.to_s).to include("Error importing 1 photo")
    expect(sent_mail.body.to_s).to include("img_2014-03-10-0.jpg")
  end

  it "stops at the ZIP size limit and still emails the user" do
    stub_const("SafeZipExtractor::MAX_ENTRIES", 1)
    build_zip("img_2014-03-09-0.jpg" => "jpeg", "img_2014-03-10-0.jpg" => "jpeg")

    described_class.perform_now(paid_user.id, upload_key)

    expect(sent_mail.body.to_s).to include("Import stopped: The ZIP has more than 1 files")
    expect(ExportStore.new.exist?(upload_key)).to eq(false)
  end
end
