require "rails_helper"
require Rails.root.join("lib/sentry_sensitive_scrubber")

RSpec.describe SentrySensitiveScrubber do
  describe ".scrub_string" do
    it "redacts where a phone gets its daily reminder, keeping the service's name" do
      expect(described_class.scrub_string("POST https://fcm.googleapis.com/fcm/send/abc:123")).to eq("POST https://fcm.googleapis.com/#{described_class::FILTERED}")
      expect(described_class.scrub_string("https://updates.push.services.mozilla.com/wpush/v2/abc")).to eq("https://updates.push.services.mozilla.com/#{described_class::FILTERED}")
    end

    it "redacts where a photo is stored, as a link or a storage key" do
      expect(described_class.scrub_string("GET https://photos.example.com/uploads/abc/2026-01-02.jpg?Expires=1")).to eq("GET https://photos.example.com/uploads/#{described_class::FILTERED}")
      expect(described_class.scrub_string("uploads/abc/2026-01-02.jpg")).to eq("uploads/#{described_class::FILTERED}")
    end

    it "redacts Bearer header values" do
      expect(described_class.scrub_string("Authorization: Bearer oauth_secret_123")).to include(described_class::FILTERED)
      expect(described_class.scrub_string("Authorization: Bearer oauth_secret_123")).not_to include("oauth_secret")
    end

    it "redacts access_token query segments" do
      url = "https://example.com/mcp?access_token=at_secret&foo=1"
      expect(described_class.scrub_string(url)).to include("access_token=#{described_class::FILTERED}")
      expect(described_class.scrub_string(url)).not_to include("at_secret")
    end

    it "redacts URL userinfo credentials such as api:MAILGUN_API_KEY@" do
      url = "https://api:key-secret-12345@api.mailgun.net/v3/domains/messages/1/attachments/0?photo.jpg"
      scrubbed = described_class.scrub_string(url)
      expect(scrubbed).to eq("https://#{described_class::FILTERED}@api.mailgun.net/v3/domains/messages/1/attachments/0?photo.jpg")
      expect(scrubbed).not_to include("key-secret-12345")
    end

    it "redacts search words, in a search's address and in one to go back to" do
      ["https://dabble.me/search?search%5Bterm%5D=burnout&page=2", "/search?page=2&search[term]=burnout",
       "/entries/7?return_to=%2Fsearch%3Fsearch%255Bterm%255D%3Dburnout", "/api/v1/search?q=burnout"].each do |url|
        expect(described_class.scrub_string(url)).to include("=#{described_class::FILTERED}")
        expect(described_class.scrub_string(url)).not_to include("burnout")
      end
      expect(described_class.scrub_string("/search?search%5Bterm%5D=burnout#entry-7")).to end_with("#{described_class::FILTERED}#entry-7")
    end
  end

  describe ".scrub_value" do
    it "filters sensitive hash keys" do
      input = { "access_token" => "secret123", "ok" => "plain" }
      out = described_class.scrub_value(input)
      expect(out["access_token"]).to eq(described_class::FILTERED)
      expect(out["ok"]).to eq("plain")
    end

    it "filters every part of an inbound email, in Sentry and in the logs" do
      parts = %w[subject body-plain body-html stripped-html stripped-text stripped-signature message-headers]
      input = parts.index_with("private journal text")
      log_filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

      expect(described_class.scrub_value(input).values.uniq).to eq([described_class::FILTERED])
      expect(log_filter.filter(input).values.uniq).to eq(["[FILTERED]"])
    end

    it "filters what a writer searched for, in Sentry and in the logs" do
      input = { "search" => { "term" => "burnout" }, "q" => "burnout", "return_to" => "/search?search%5Bterm%5D=burnout" }
      log_filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

      expect(described_class.scrub_value(input).to_s).not_to include("burnout")
      expect(log_filter.filter(input).to_s).not_to include("burnout")
      # As Rails filters a logged address: each name as it's written there.
      expect(log_filter.filter("search%5Bterm%5D" => "burnout", "search[term]" => "burnout").values.uniq).to eq(["[FILTERED]"])
    end

    it "filters private journal content keys including entry[entry]" do
      input = {
        "body" => "private journal text",
        "raw_body" => "full email body",
        "html" => "<p>private</p>",
        "stripped_html" => "<p>stripped</p>",
        "original_email_body" => "original",
        "original_email" => { "body-plain" => "plain" },
        "text_body" => "mcp text",
        "entry_template" => [{ "text" => "private template heading" }],
        "entry_templates" => [{ "name" => "private name" }],
        "template_name" => "private name",
        "subject" => "Sunday journal",
        "params" => {
          "entry" => {
            "body" => "nested private",
            "entry" => "web form journal body",
            "added" => "words appended in Write",
            "date" => "2026-07-15"
          }
        }
      }
      out = described_class.scrub_value(input)
      expect(out["body"]).to eq(described_class::FILTERED)
      expect(out["raw_body"]).to eq(described_class::FILTERED)
      expect(out["html"]).to eq(described_class::FILTERED)
      expect(out["stripped_html"]).to eq(described_class::FILTERED)
      expect(out["original_email_body"]).to eq(described_class::FILTERED)
      expect(out["original_email"]).to eq(described_class::FILTERED)
      expect(out["text_body"]).to eq(described_class::FILTERED)
      expect(out["entry_template"]).to eq(described_class::FILTERED)
      expect(out["entry_templates"]).to eq(described_class::FILTERED)
      expect(out["template_name"]).to eq(described_class::FILTERED)
      expect(out["subject"]).to eq(described_class::FILTERED)
      expect(out["params"]["entry"]["body"]).to eq(described_class::FILTERED)
      expect(out["params"]["entry"]["entry"]).to eq(described_class::FILTERED)
      expect(out["params"]["entry"]["added"]).to eq(described_class::FILTERED)
      expect(out["params"]["entry"]["date"]).to eq("2026-07-15")
    end
  end
end
