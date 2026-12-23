# frozen_string_literal: true

require "rails_helper"
require "zip"

RSpec.describe ImportAppleJournalJob, type: :job do
  include_context "has all objects"
  include_context "with export storage"

  let(:upload_key) { "exports/imports/test/apple_journal/#{SecureRandom.uuid}.zip" }
  let(:sent_mail) { ActionMailer::Base.deliveries.last }

  before { ActionMailer::Base.deliveries.clear }

  def upload(files)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "export.zip")
      Zip::File.open(path, create: true) do |zip|
        files.each { |name, bytes| zip.get_output_stream(name) { |f| f.write(bytes) } }
      end
      ExportStore.new.upload(upload_key, path)
    end
  end

  it "imports the stored ZIP, emails the person, and deletes the upload" do
    upload("AppleJournalEntries/Entries/2025-06-09.html" =>
             "<div class='pageHeader'>Monday, June 9, 2025</div><div class='bodyText'><p>Hello</p></div>",
           "AppleJournalEntries/Entries/<b>x.html" => "<div class='pageHeader'>?</div>")

    described_class.perform_now(paid_user.id, upload_key)

    expect(paid_user.existing_entry("2025-06-09").body).to eq("<p>Hello</p>")
    expect(sent_mail.subject).to eq("Import of Apple Journal entries is complete")
    expect(sent_mail.body.to_s).to include("Finished importing 1 entry from Apple Journal. You can view them at http://localhost/entries.")
    expect(sent_mail.body.to_s).to include("&lt;b&gt;x.html")
    expect(ExportStore.new.exist?(upload_key)).to eq(false)
  end

  it "emails the person when the ZIP isn't an Apple Journal export" do
    upload("notes.txt" => "hi")

    described_class.perform_now(paid_user.id, upload_key)

    expect(sent_mail.subject).to eq("Apple Journal import failed")
    expect(sent_mail.body.to_s).to include("No Apple Journal entries found in the ZIP")
  end
end
