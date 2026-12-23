# frozen_string_literal: true

require "rails_helper"

# Covers the Rack-level middleware in config/application.rb: the bad-request
# guard (malformed bodies/params become a 400, not a 500).
RSpec.describe "Rack middleware", type: :request do
  describe "bad request guard" do
    it "returns 400 for a truncated multipart body" do
      post "/", params: "--abc123\r\ncontent-disposition: form-data; name=\"x\"\r\n\r\nval",
                headers: { "CONTENT_TYPE" => "multipart/form-data; boundary=abc123" }

      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include("EmptyContentError")
    end

    it "returns 400 for a multipart boundary that is too long" do
      post "/", params: "--#{'a' * 80}\r\n", headers: { "CONTENT_TYPE" => "multipart/form-data; boundary=#{'a' * 80}" }

      expect(response).to have_http_status(:bad_request)
      expect(response.body).to include("BoundaryTooLongError")
    end

    it "returns 400 for conflicting parameter types" do
      get "/?entry=1&entry[body]=2"

      expect(response).to have_http_status(:bad_request)
      expect(response.media_type).to eq("text/plain")
    end
  end
end
