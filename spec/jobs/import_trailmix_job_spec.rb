# frozen_string_literal: true

require "rails_helper"

RSpec.describe ImportTrailmixJob, type: :job do
  include_context "has all objects"
  include_context "with export storage"

  it "imports the stored JSON, emails the person, and deletes the upload" do
    ActionMailer::Base.deliveries.clear
    key = "exports/imports/test/trailmix/#{SecureRandom.uuid}.json"
    Tempfile.create("trailmix") do |file|
      file.write([{ body: "A good day", date: "2020-01-01" }].to_json)
      file.close
      ExportStore.new.upload(key, file.path)
    end

    described_class.perform_now(paid_user.id, key)

    expect(paid_user.existing_entry("2020-01-01").body).to include("A good day")
    expect(ActionMailer::Base.deliveries.last.body.to_s).to include("http://localhost/entries")
    expect(ExportStore.new.exist?(key)).to eq(false)
  end
end
