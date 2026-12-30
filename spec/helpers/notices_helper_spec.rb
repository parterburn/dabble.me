require "rails_helper"

RSpec.describe NoticesHelper, type: :helper do
  it "puts a few plain words in the pill" do
    ["Entry saved", "Entry deleted", "Merged with September 30", "Your first entry is saved.", "Settings saved"].each do |text|
      expect(helper.brief_notice?(text)).to be(true), text
    end
  end

  it "leaves the rest to a card" do
    [nil, "", "Welcome! Your gift is here.", "<a href='/pro'>See PRO</a>", "Tom &amp; Co. saved", "We'll email you a link to download your export."].each do |text|
      expect(helper.brief_notice?(text)).to be_falsey, text.inspect
    end
  end
end
