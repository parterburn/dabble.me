# frozen_string_literal: true

require "rails_helper"

RSpec.describe "public/site.webmanifest" do
  let(:manifest) { JSON.parse(Rails.public_path.join("site.webmanifest").read) }

  it "opens the Home Screen app full screen on Today" do
    expect(manifest).to include("start_url" => "/today", "display" => "standalone")
  end

  it "calls it by the logo's name" do
    expect(manifest).to include("name" => "Dabble me.", "short_name" => "Dabble me.")
  end

  # Chrome won't install a site whose only icons are maskable.
  it "has a plain icon and a maskable one at both sizes, and every file exists" do
    icons = manifest["icons"].map { |icon| icon.values_at("purpose", "sizes") }
    expect(icons).to match_array(%w[any maskable].product(%w[192x192 512x512]))
    expect(manifest["icons"].map { |icon| Rails.public_path.join(icon["src"].delete_prefix("/")) }).to all(exist)
  end
end
