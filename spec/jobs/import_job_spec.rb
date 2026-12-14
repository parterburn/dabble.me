# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe ImportJob, type: :job do
  include_context "has all objects"

  let(:upload_dir) { ImportUploadStore::BASE_DIR.join("ohlife", paid_user.user_key, SecureRandom.uuid) }
  let(:zip_path) { upload_dir.join("upload.zip").to_s }
  let(:sent_mail) { ActionMailer::Base.deliveries.last }

  before do
    FileUtils.mkdir_p(upload_dir)
    ActionMailer::Base.deliveries.clear
    allow_any_instance_of(ImageUploader).to receive(:cache!)
    allow_any_instance_of(ImageUploader).to receive(:store!)
  end

  after { FileUtils.rm_rf(ImportUploadStore::BASE_DIR) }

  def build_zip(files)
    Zip::File.open(zip_path, create: true) do |zip|
      files.each do |name, bytes|
        zip.get_output_stream(name) { |f| f.write(bytes) }
      end
    end
  end

  it "attaches OhLife photos to entries on the same date, emails the user, and cleans up" do
    paid_user.entries.create!(date: Date.new(2014, 3, 9), body: "<p>That day</p>")
    build_zip("photos/img_2014-03-09-0.jpg" => "jpeg", "notes.txt" => "ignored")

    described_class.perform_now(paid_user.id, zip_path)

    expect(sent_mail.to).to eq([paid_user.email])
    expect(sent_mail.body.to_s).to include("Finished importing 1 photo.")
    expect(File.exist?(upload_dir)).to eq(false)
  end

  it "reports photos without a matching entry as errors" do
    build_zip("img_2014-03-10-0.jpg" => "jpeg")

    described_class.perform_now(paid_user.id, zip_path)

    expect(sent_mail.body.to_s).to include("Error importing 1 photo")
    expect(sent_mail.body.to_s).to include("img_2014-03-10-0.jpg")
  end

  it "stops at the ZIP size limit and still emails the user" do
    stub_const("SafeZipExtractor::MAX_ENTRIES", 1)
    build_zip("img_2014-03-09-0.jpg" => "jpeg", "img_2014-03-10-0.jpg" => "jpeg")

    described_class.perform_now(paid_user.id, zip_path)

    expect(sent_mail.body.to_s).to include("Import stopped: The ZIP has more than 1 files")
    expect(File.exist?(upload_dir)).to eq(false)
  end
end
