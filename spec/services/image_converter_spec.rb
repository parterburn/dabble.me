# frozen_string_literal: true

require "rails_helper"

RSpec.describe ImageConverter do
  it "saves at the size and quality photos are stored at" do
    photo = photo_like(1, width: 2400, height: 1800)
    source = Tempfile.new(["photo", ".png"])
    photo.pngsave(source.path)

    converted = described_class.new(tempfile: source).call
    image = Vips::Image.new_from_file(converted.path)
    expect([image.width, image.height]).to eq([1800, 1350])

    # libvips' own default is 75, which softens a photo before it ever reaches a collage.
    expected = photo.thumbnail_image(1800).jpegsave_buffer(Q: ImageUploader::QUALITY).bytesize
    expect(File.size(converted.path)).to be_within(expected * 0.1).of(expected)
  ensure
    source&.close!
    converted&.close!
  end
end
