# frozen_string_literal: true

require "openssl"

# Signed photo links: `include_context "signed photo links"` sets a throwaway key pair.
RSpec.shared_context "signed photo links" do
  include ActiveSupport::Testing::TimeHelpers

  let(:photo_link_key) { PHOTO_LINK_SPEC_KEY }

  before do
    stub_const("ENV", ENV.to_h.merge("PHOTO_LINK_KEY_ID" => "KTEST", "PHOTO_LINK_PRIVATE_KEY" => photo_link_key.to_pem))
    allow_any_instance_of(ImageUploader).to receive(:url) do |uploader|
      "https://dabble-me.s3.amazonaws.com/uploads/#{uploader.model.user.image_key}/2026-01-02/lake.jpg"
    end
  end

  after { travel_back }

  # The expiry in a link, after checking the signature covers that exact address and expiry.
  def verified_expiry(link)
    address, query = link.sub(%r{\Ahttps://dabble\.me/cdn-cgi/image/[^/]+/}, "").split("?", 2)
    params = Rack::Utils.parse_query(query)
    policy = %({"Statement":[{"Resource":"#{address}","Condition":{"DateLessThan":{"AWS:EpochTime":#{params.fetch('Expires')}}}}]})
    signature = Base64.strict_decode64(params.fetch("Signature").tr("-_~", "+=/"))
    raise "bad signature: #{link}" unless photo_link_key.public_key.verify("SHA1", signature, policy)

    Time.zone.at(params["Expires"].to_i)
  end
end

PHOTO_LINK_SPEC_KEY = OpenSSL::PKey::RSA.new(2048)
