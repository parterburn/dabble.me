# frozen_string_literal: true

require "rails_helper"

RSpec.describe ImportUploadJob, type: :job do
  include_context "has all objects"
  include_context "with export storage"
  include ActiveJob::TestHelper

  let(:upload_key) { "exports/imports/test/text/#{SecureRandom.uuid}.txt" }

  before do
    paid_user
    clear_enqueued_jobs
    ActionMailer::Base.deliveries.clear
    Tempfile.create("text") do |file|
      file.write("2014-10-02\n\nHello")
      file.close
      ExportStore.new.upload(upload_key, file.path)
    end
  end

  it "tries again when storage is down, and imports once it is back" do
    calls = 0
    allow_any_instance_of(ExportStore).to receive(:download).and_wrap_original do |original, *args|
      calls += 1
      raise Excon::Error::Timeout, "read timeout" if calls == 1

      original.call(*args)
    end

    perform_enqueued_jobs { ImportTextJob.perform_later(paid_user.id, upload_key) }

    expect(calls).to eq(2)
    expect(paid_user.existing_entry("2014-10-02").body).to eq("<p>Hello</p>")
    expect(ActionMailer::Base.deliveries.last.subject).to eq("Plain text import is complete")
  end

  it "emails the person once it gives up" do
    allow_any_instance_of(ExportStore).to receive(:download).and_raise(Excon::Error::Timeout.new("read timeout"))

    perform_enqueued_jobs { ImportTextJob.perform_later(paid_user.id, upload_key) }

    failures = ActionMailer::Base.deliveries.select { |mail| mail.subject == "Plain text import failed" }
    expect(failures.size).to eq(1)
  end

  it "does not call a finished import failed when the completion email cannot be queued" do
    allow_any_instance_of(ImportTextJob).to receive(:deliver_completion_email).and_raise(RedisClient::CannotConnectError)
    allow(Sentry).to receive(:capture_exception)

    ImportTextJob.perform_now(paid_user.id, upload_key)

    expect(paid_user.existing_entry("2014-10-02").body).to eq("<p>Hello</p>")
    expect(ActionMailer::Base.deliveries.map(&:subject)).not_to include("Plain text import failed")
    expect(Sentry).to have_received(:capture_exception)
  end
end
