# frozen_string_literal: true

require "rails_helper"

RSpec.describe ImportDayOneJob, type: :job do
  include_context "has all objects"
  include_context "with export storage"
  include ActiveJob::TestHelper

  it "imports entries, emails the user, and cleans up the upload" do
    dir = Dir.mktmpdir
    zip_path = File.join(dir, "upload.zip")
    upload_key = "exports/imports/test/day_one/#{SecureRandom.uuid}.zip"

    require "zip"
    Zip::File.open(zip_path, create: true) do |zip|
      zip.get_output_stream("Journal.json") do |f|
        f.write({
          "entries" => [
            {
              "creationDate" => "2018-05-05T10:00:00Z",
              "timeZone" => "UTC",
              "text" => "Job import works"
            }
          ]
        }.to_json)
      end
    end

    ExportStore.new.upload(upload_key, zip_path)

    expect {
      described_class.perform_now(paid_user.id, upload_key)
    }.to have_enqueued_job(ActionMailer::MailDeliveryJob).with { |*args|
      expect(args.to_s).to include("Import of Day One entries is complete")
    }

    entry = paid_user.existing_entry("2018-05-05")
    expect(entry.body).to include("Job import works")
    expect(entry.inspiration.category).to eq("Day One")
    expect(ExportStore.new.exist?(upload_key)).to eq(false)
  ensure
    FileUtils.rm_rf(dir)
  end
end
