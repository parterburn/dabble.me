require 'rails_helper'

RSpec.describe ImageCollageJob, type: :job do
  include_context 'has all objects'
  include ActiveJob::TestHelper

  let(:message_id) { 'ABC-123@icloud.com' }

  describe '.perform_later_for_mailgun' do
    it 'waits for Mailgun to index the stored event before running' do
      # ActiveJob::TestHelper already installs a test adapter for this example.
      expect do
        described_class.perform_later_for_mailgun(paid_entry.id, message_id: message_id)
      end.to have_enqueued_job(described_class)
        .with(paid_entry.id, message_id: message_id)
        .at(a_value_within(1.second).of(described_class::MAILGUN_INDEX_DELAY.from_now))
    end
  end

  describe '.perform_later_for_mailgun with recipient_key' do
    it 'passes along the posting address the email was accepted on' do
      expect do
        described_class.perform_later_for_mailgun(paid_entry.id, message_id: message_id, recipient_key: paid_user.user_key)
      end.to have_enqueued_job(described_class).with(paid_entry.id, message_id: message_id, recipient_key: paid_user.user_key)
    end
  end

  describe '#message_from_user?' do
    let(:job) do
      described_class.new.tap do |j|
        j.instance_variable_set(:@user, paid_user)
        j.instance_variable_set(:@recipient_key, recipient_key)
      end
    end
    let(:recipient_key) { nil }
    let(:stranger) { 'someone@example.com' }

    context 'when the user resets their address after the email was accepted' do
      let(:recipient_key) { paid_user.user_key }

      it 'still accepts the stored message' do
        message = { 'recipients' => "#{recipient_key}@#{ENV['SMTP_DOMAIN']}", 'from' => stranger }
        paid_user.rotate_user_key!

        expect(job.send(:message_from_user?, message)).to be(true)
      end
    end

    it "accepts a message to the user's current address" do
      message = { 'recipients' => "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}", 'from' => stranger }

      expect(job.send(:message_from_user?, message)).to be(true)
    end

    it "rejects someone else's message" do
      message = { 'recipients' => "uotheruser12345678901@#{ENV['SMTP_DOMAIN']}", 'from' => stranger }

      expect(job.send(:message_from_user?, message)).to be(false)
    end
  end

  describe '#collage_from_mailgun_attachments' do
    it 'raises MailgunStoredEventNotFound when no stored event is found' do
      events_conn = instance_double(Faraday::Connection)
      empty_resp = instance_double(Faraday::Response, success?: true, status: 200, body: { 'items' => [] })
      allow(Faraday).to receive(:new).and_return(events_conn)
      allow(events_conn).to receive(:get).and_return(empty_resp)
      allow_any_instance_of(described_class).to receive(:sleep)

      job = described_class.new
      job.instance_variable_set(:@message_id, message_id)
      job.instance_variable_set(:@user, paid_user)

      expect do
        job.send(:collage_from_mailgun_attachments)
      end.to raise_error(described_class::MailgunStoredEventNotFound, /#{message_id}/)
    end
  end

  describe '#collage_from_mailgun_attachments with ignored images' do
    it "leaves out attachments the user's rules ignore and does not put the API key in a URL" do
      logo = signature_logo.pngsave_buffer
      IgnoredEmailImage.new(user: paid_user, kind: "filename").tap { |rule| rule.value = "b_logo.png" }.save!
      allow(CollageGenerator).to receive(:fetch).and_return(stored_copy(logo))
      IgnoredEmailImage.new(user: paid_user, kind: "image").tap { |rule| rule.value = "https://cdn.example.com/sig.jpg" }.save!

      original_key = ENV["MAILGUN_API_KEY"]
      ENV["MAILGUN_API_KEY"] = "key-secret-12345"
      photo = jpeg_bytes(photo_like(1))
      attachment = ->(id, name, type = "image/jpeg") { { "content-type" => type, "size" => 50_000, "name" => name, "url" => "https://storage.mailgun.net/#{id}" } }
      message = {
        "recipients" => "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}",
        "attachments" => [attachment.("a1", "B_Logo.png", "image/png"), attachment.("a2", "IMG_1.jpg"), attachment.("a3", "IMG_2.jpg"), attachment.("a4", "image003.png", "image/png")]
      }
      allow(MailgunStorageClient).to receive(:get) do |url|
        body = if url.include?("/v3/messages/abc")
          message.to_json
        elsif url.end_with?("/a4")
          logo
        else
          photo
        end
        MailgunStorageClient::Response.new(body: body, status: 200, content_type: "image/jpeg")
      end

      job = described_class.new
      job.instance_variable_set(:@message_id, message_id)
      job.instance_variable_set(:@user, paid_user)
      allow(job).to receive(:fetch_mailgun_stored_event).and_return([{ "storage" => { "url" => "https://storage.mailgun.net/v3/messages/abc" } }, []])
      allow(job).to receive(:publish_bytes) { |_body, filename| "https://owned.example/#{filename}" }
      allow(job).to receive(:collage_from_urls) { |urls| urls }

      urls = job.send(:collage_from_mailgun_attachments)

      expect(urls.compact).to eq(%w[https://owned.example/IMG_1.jpg https://owned.example/IMG_2.jpg])
      expect(urls.join).not_to include("key-secret-12345")
      expect(urls.join).not_to include("@")
      expect(MailgunStorageClient).to have_received(:get).with("https://storage.mailgun.net/a2")
      expect(MailgunStorageClient).not_to have_received(:get).with(a_string_including("key-secret-12345"))
    ensure
      ENV["MAILGUN_API_KEY"] = original_key
    end
  end

  describe "#collage_from_urls HEIC" do
    it "downloads through SafeRemoteFetch and does not use URI.open" do
      job = described_class.new
      job.instance_variable_set(:@user, paid_user)
      fetched = SafeRemoteFetch::Result.new(body: "heic-bytes", content_type: "image/heic", final_url: "https://cdn.example.com/pic.heic")
      allow(SafeRemoteFetch).to receive(:fetch).and_return(fetched)
      expect(URI).not_to receive(:open)
      converter = instance_double(ImageConverter, tmp_s3_url: "https://owned.example/converted.jpg")
      allow(ImageConverter).to receive(:new).and_return(converter)

      url = job.send(:collage_from_urls, ["https://cdn.example.com/pic.heic"])

      expect(url).to eq("https://owned.example/converted.jpg")
      expect(SafeRemoteFetch).to have_received(:fetch).with("https://cdn.example.com/pic.heic", hash_including(:open_timeout, :read_timeout))
    end
  end

  describe "a photo already on the entry" do
    let(:old_url) { "https://cdn.example.com/old.jpg" }
    let(:new_url) { "https://cdn.example.com/new.jpg" }

    before do
      paid_entry.update_column(:image, "old.jpg")
      stub_request(:head, %r{amazonaws\.com/.*old\.jpg}).to_return(headers: { "Content-Type" => "image/jpeg", "Content-Length" => "5", "Last-Modified" => Time.current.httpdate, "ETag" => "abc" })
      allow_any_instance_of(Entry).to receive(:image_url_cdn).and_return(old_url)
      photo = jpeg_bytes(photo_like(1))
      allow(SafeRemoteFetch).to receive(:fetch) do |url, **|
        if url == old_url
          SafeRemoteFetch::Result.new(error: :http_error)
        else
          SafeRemoteFetch::Result.new(body: photo, content_length: photo.bytesize, content_type: "image/jpeg", final_url: url)
        end
      end
    end

    it "is never replaced by the new photo when it can't be loaded: the job retries, then tells the writer" do
      expect_any_instance_of(Entry).not_to receive(:image=)
      ActionMailer::Base.deliveries.clear

      described_class.perform_later(paid_entry.id, urls: [new_url])
      perform_enqueued_jobs(only: described_class)
      expect(enqueued_jobs.count { |job| job["job_class"] == described_class.name }).to eq(1)

      perform_enqueued_jobs { described_class.perform_later(paid_entry.id, urls: [new_url]) }
      paid_entry.reload
      expect(paid_entry[:image]).to eq("old.jpg")
      expect(paid_entry.image_error).to eq(described_class::KEPT_PHOTO_MESSAGE)
      expect(paid_entry).not_to be_uploading_image
      mail = ActionMailer::Base.deliveries.find { |sent| sent.to == [paid_user.email] }
      expect(mail.body.encoded).not_to include(old_url)
      expect(SafeRemoteFetch).not_to have_received(:fetch).with(new_url, any_args)
    end

    it "is kept when it is a HEIC that can't be converted" do
      job = described_class.new
      job.instance_variable_set(:@user, paid_user)
      allow(SafeRemoteFetch).to receive(:fetch).and_return(SafeRemoteFetch::Result.new(error: :http_error))

      expect { job.send(:collage_from_urls, [new_url], keep: "https://cdn.example.com/old.heic") }
        .to raise_error(CollageGenerator::KeptPhotoUnavailable)
    end
  end

  describe "adding to an entry's photo" do
    let(:cdn) { ->(name) { "https://cdn.example.com/#{name}" } }
    let(:photo) { jpeg_bytes(photo_like(1)) }
    let(:unreadable) { [] }
    let(:between) { [] }

    before do
      ActionMailer::Base.deliveries.clear
      stub_stored_photos
      paid_entry.update_columns(image: "old.jpg")
      allow_any_instance_of(described_class).to receive(:sleep)
      allow_any_instance_of(Entry).to receive(:image_url_cdn) { |entry, **| cdn.(entry[:image]) if entry.image_stored? }
      allow(UploadToS3).to receive(:new).and_return(instance_double(UploadToS3, call: double(public_url: cdn.("collage.jpg"))))
      allow(SafeRemoteFetch).to receive(:fetch) do |url, **|
        between.shift&.call if url == cdn.("collage.jpg")
        if unreadable.include?(url)
          SafeRemoteFetch::Result.new(error: :http_error)
        else
          SafeRemoteFetch::Result.new(body: photo, content_length: photo.bytesize, content_type: "image/jpeg", final_url: url)
        end
      end
    end

    def add(*names, **options)
      perform_enqueued_jobs { described_class.perform_later(paid_entry.id, urls: names.map(&cdn), **options) }
      paid_entry.reload
    end

    it "starts over when another photo was saved while the collage was being made" do
      between << -> { Entry.where(id: paid_entry.id).update_all(image: "other.jpg") }
      kept = []
      allow(CollageGenerator).to receive(:new).and_wrap_original do |original, **options|
        kept << options[:keep] if options[:keep]
        original.call(**options)
      end

      add("new.jpg")

      expect(kept).to eq([[cdn.("old.jpg")], [cdn.("other.jpg")]])
      expect(paid_entry[:image]).to include("collage")
      expect(paid_entry.image_error).to be_blank
    end

    it "adds the photos it can read and tells the writer about the one it can't" do
      unreadable << cdn.("bad.jpg")

      add("bad.jpg", "good.jpg")

      expect(paid_entry[:image]).to include("collage")
      expect(paid_entry.image_error).to eq("We couldn't read one of the photos you added, so we left it out.")
      expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[paid_user.email]])
      expect(paid_entry).not_to be_uploading_image
    end

    it "leaves the entry's photo as it is when none of the new ones can be read" do
      unreadable.push(cdn.("bad.jpg"), cdn.("worse.jpg"))

      add("bad.jpg", "worse.jpg")

      expect(paid_entry[:image]).to eq("old.jpg")
      expect(paid_entry.image_error).to eq("We couldn't read 2 of the photos you added, so we left them out.")
    end

    it "tells the writer when the collage can't be made" do
      allow_any_instance_of(CollageGenerator).to receive(:build_grid).and_raise(Vips::Error, "bad")

      add("new.jpg")

      expect(paid_entry[:image]).to eq("old.jpg")
      expect(paid_entry.image_error).to include("could not be generated or saved")
    end

    describe "with the photo of an entry merged into it" do
      let(:moved_photo) { { date: "2025-03-04T00:00:00Z", image: "moved.jpg" } }
      let(:old_day) { paid_user.reload.existing_entry("2025-03-04") }

      it "deletes the moved file once the photo is saved here" do
        add(moved_photo: moved_photo)

        expect(paid_entry[:image]).to include("collage")
        expect(paid_entry.image_error).to be_blank
        expect(a_request(:delete, %r{2025-03-04/moved\.jpg})).to have_been_made.once
        expect(old_day).to be_nil
      end

      it "puts the photo back on its own day and says so when it can't be loaded" do
        unreadable << cdn.("moved.jpg")

        add("new.jpg", moved_photo: moved_photo)

        expect(old_day).to have_attributes(body: "<p></p>", image_stored?: true)
        expect(old_day[:image]).to eq("moved.jpg")
        expect(paid_entry[:image]).to eq("old.jpg")
        expect(paid_entry.image_error).to eq("We moved your words here, but couldn't move the photo. It's back on your March 4, 2025 entry. " \
                                             "The new photos weren't added either.")
      end

      it "puts it back beside words written on that day since" do
        unreadable << cdn.("moved.jpg")
        create(:entry, user: paid_user, date: Time.utc(2025, 3, 4), body: "<p>New words</p>")

        add(moved_photo: moved_photo)

        expect(old_day.body).to eq("<p>New words</p>")
        expect(old_day[:image]).to eq("moved.jpg")
      end

      it "leaves a photo added to that day since alone" do
        unreadable << cdn.("moved.jpg")
        create(:entry, user: paid_user, date: Time.utc(2025, 3, 4)).update_columns(image: "newer.jpg")

        add(moved_photo: moved_photo)

        expect(old_day[:image]).to eq("newer.jpg")
        expect(paid_entry.image_error).to include("Please add it again")
      end
    end
  end

  describe 'retry_on MailgunStoredEventNotFound' do
    it 're-enqueues with polynomial backoff instead of raising on wait calculation' do
      allow_any_instance_of(described_class).to receive(:collage_from_mailgun_attachments)
        .and_raise(described_class::MailgunStoredEventNotFound.new(message_id))

      described_class.perform_later(paid_entry.id, message_id: message_id)

      expect { perform_enqueued_jobs(only: described_class) }.not_to raise_error
      expect(enqueued_jobs.count { |job| job['job_class'] == described_class.name }).to eq(1)
    end
  end

  describe '.record_mailgun_lookup_failure' do
    before do
      allow(Sentry).to receive(:capture_message)
      allow(Sentry).to receive(:set_user)
      allow(EntryMailer).to receive_message_chain(:image_error, :deliver_later)
      allow(Rails.cache).to receive(:read).and_return(true)
    end

    it 'records the lookup failure after retries are exhausted' do
      error = described_class::MailgunStoredEventNotFound.new(message_id, lookup_log: [{ attempt: 0 }])
      job = described_class.new
      allow(job).to receive(:arguments).and_return([paid_entry.id, { message_id: message_id }])
      allow(job).to receive(:executions).and_return(described_class::MAILGUN_LOOKUP_JOB_ATTEMPTS)

      described_class.record_mailgun_lookup_failure(job, error)

      expect(Sentry).to have_received(:capture_message).with(
        'Mailgun events lookup failed for collage attachments',
        hash_including(
          level: :warning,
          extra: hash_including(
            message_id: message_id,
            lookup_attempts: [{ attempt: 0 }]
          )
        )
      )
      expect(paid_entry.reload.image_error).to eq("No last message found for message ID #{message_id}")
      expect(paid_entry).not_to be_uploading_image
    end
  end
end
