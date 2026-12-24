# frozen_string_literal: true

require "rails_helper"

RSpec.describe ProcessEntryImageJob, type: :job do
  include_context "has all objects"

  let(:key) { "uploads/tmp/new.jpg" }
  let(:joins_collage) { have_received(:perform_later).with(paid_entry.id, urls: [Mcp::PresignedImageUpload.public_url(key)]) }

  before do
    stub_stored_photos
    stored = double(key: key, body: jpeg_bytes(photo_like(1)), content_type: "image/jpeg", public_url: "https://cdn.example.com/new.jpg", destroy: true)
    bucket = double(files: double(get: stored, new: stored))
    allow_any_instance_of(described_class).to receive(:upload_bucket).and_return(bucket)
    allow(ImageCollageJob).to receive(:perform_later)
  end

  it "saves the photo to an entry without one" do
    described_class.new.perform(paid_entry.id, key)

    expect(paid_entry.reload[:image]).to end_with("new.jpg")
    expect(ImageCollageJob).not_to have_received(:perform_later)
  end

  it "joins a photo that was saved since it was sent" do
    paid_entry.update_columns(image: "other.jpg")

    described_class.new.perform(paid_entry.id, key)

    expect(paid_entry.reload[:image]).to eq("other.jpg")
    expect(ImageCollageJob).to joins_collage
  end

  it "joins a photo saved while this one was being read" do
    allow_any_instance_of(described_class).to receive(:fog_bytes) do
      Entry.where(id: paid_entry.id).update_all(image: "other.jpg")
      jpeg_bytes(photo_like(1))
    end

    described_class.new.perform(paid_entry.id, key)

    expect(paid_entry.reload[:image]).to eq("other.jpg")
    expect(ImageCollageJob).to joins_collage
  end
end
