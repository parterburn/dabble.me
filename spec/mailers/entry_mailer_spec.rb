require "rails_helper"

RSpec.describe EntryMailer do
  describe "#send_entry" do
    let(:user) { create(:user, send_timezone: "Mountain Time (US & Canada)") }
    let(:send_day) { Time.find_zone(user.send_timezone).local(2026, 11, 8, 8) }
    let!(:past_entries) do
      (1..6).map { |n| create(:entry, user: user, date: Date.new(2025, 11, n + 1), body: "Entry #{n}") }
    end
    let(:remembered) { past_entries.last } # Nov 7, 2025

    before do
      allow(user).to receive(:days_since_last_post).and_return(1)
    end

    def deliver(entry, on: send_day)
      allow(user).to receive(:random_entry).and_return(entry)
      email = described_class.send_entry(user, nil, send_day: on)
      [email.html_part.body.decoded, email.text_part.body.decoded]
    end

    it "says how many entries they've written this year, counting up to the email's day" do
      [Date.new(2026, 1, 1), Date.new(2026, 6, 15), Date.new(2026, 11, 8)].each { |date| create(:entry, user: user, date: date) }
      create(:entry, user: user, date: Date.new(2026, 11, 20)) # dated after the email

      html, text = deliver(remembered)

      expect(html).to include("You've written 3 entries in 2026.")
      expect(text).to include("You've written 3 entries in 2026.")
      expect(html + text).not_to include("streak")
    end

    it "links to a new email with the chosen template, without the headings a reply would trim away" do
      runs = EntryTemplateLibrary.find("one-one-one").runs
      user.update!(plan: "PRO Monthly PayHere", app_settings_hash: EntryTemplates.store({ "reminder_template_id" => "t1" },
                                                                                        [{ "id" => "t1", "name" => "One-One-One", "runs" => runs, "library" => nil }]))

      html, text = deliver(remembered)

      expect(html).to include("Write with One-One-One")
      expect(html).not_to include("<b>One win</b>")
      mailto = "mailto:#{user.user_key}@test?subject=2026-11-08&amp;body=One%20win%0A%0A%0AOne%20point"
      expect(html).to include(mailto)
      expect(text).not_to include("One win\n")
      expect(text).to include("mailto:#{user.user_key}@test?subject=2026-11-08&body=One%20win")

      # Templates are PRO's.
      user.update!(plan: "Free")
      html, text = deliver(remembered)
      expect(html + text).not_to include("Write with")
    end

    it "leaves the link out when the template would make it too long for mail apps" do
      runs = [{ "text" => "A long heading " * 200 }]
      user.update!(plan: "PRO Monthly PayHere", app_settings_hash: EntryTemplates.store({ "reminder_template_id" => "t1" },
                                                                                        [{ "id" => "t1", "name" => "Long", "runs" => runs, "library" => nil }]))
      html, text = deliver(remembered)
      expect(html + text).not_to include("Write with")
    end

    it "leaves templates out unless one's chosen" do
      html, text = deliver(remembered)
      expect(html + text).not_to include("Write with")
    end

    it "says 'entry' for one" do
      create(:entry, user: user, date: Date.new(2026, 3, 2))

      expect(deliver(remembered).last).to include("You've written 1 entry in 2026.")
    end

    it "leaves the count out in January" do
      create(:entry, user: user, date: Date.new(2026, 1, 3))
      html, text = deliver(remembered, on: Time.find_zone(user.send_timezone).local(2026, 1, 31, 8))

      expect(html + text).not_to include("You've written")
      expect(text).to include("Reply to this email with your entry for January 31.\n")
    end

    it "starts the count on February 1" do
      create(:entry, user: user, date: Date.new(2026, 1, 3))

      expect(deliver(remembered, on: Time.find_zone(user.send_timezone).local(2026, 2, 1, 8)).last).to include("You've written 1 entry in 2026.")
    end

    it "leaves the count out when they haven't written yet this year" do
      html, text = deliver(remembered) # past_entries are all in 2025

      expect(html + text).not_to include("You've written")
    end

    it "introduces an entry from this day in an earlier year, bold, with the date linked" do
      on_this_day = create(:entry, user: user, date: Date.new(2025, 11, 8), body: "Limelight Hotel")
      html, text = deliver(on_this_day)

      link = %r{<a class="hover-line" href="[^"]*/entries/2025/11/8">Sat, Nov 8, 2025</a>}
      expect(html).to match(%r{<b>\s*On this day 1 year ago • #{link.source} you wrote\.\.\.\s*</b>})
      expect(text).to include("On this day 1 year ago • Sat, Nov 8, 2025 you wrote...")
      expect(html + text).not_to include("Remember this?")
    end

    it "leaves out the empty paragraph of a photo-only entry, and keeps a written one's words" do
      remembered.update_column(:body, "<p></p>")
      html, = deliver(Entry.find(remembered.id))
      expect(html).not_to match(%r{<p>\s*<p></p>\s*</p>})

      remembered.update_column(:body, "<p>Words here</p>")
      expect(deliver(Entry.find(remembered.id)).first).to include("Words here")
    end

    it "says a photo-only entry is a photo when its photo isn't in the email" do
      remembered.update_column(:body, "<p></p>")
      entry = Entry.find(remembered.id)
      allow(entry).to receive_messages(image_stored?: true, image_url_cdn: "https://example.test/photo.jpg")
      expect(deliver(entry).first.force_encoding("UTF-8")).to include("<p>📷 Photo</p>")
    end

    it "rewinds to any other day" do
      html, text = deliver(remembered)

      expect(html).to include("Rewind 1 year • <a")
      expect(html).to include(">Fri, Nov 7, 2025</a> you wrote...")
      expect(text).to include("Rewind 1 year • Fri, Nov 7, 2025 you wrote...")
    end

    it "says how many entries there are from this day when the past entry itself is left out" do
      create(:entry, user: user, date: Date.new(2025, 11, 8), body: "Limelight Hotel")
      create(:entry, user: user, date: Date.new(2023, 11, 8), body: "A walk")
      user.update!(send_past_entry: false)
      html, text = deliver(nil)

      expect(html).to match(%r{You have <a class="hover-line" href="[^"]*/today">2 entries</a> from this day in past years\.})
      expect(text).to include("You have 2 entries from this day in past years:")
      expect(html + text).not_to include("Limelight Hotel", "you wrote...")
    end

    it "leaves the words left out of past entries out of that count too" do
      create(:entry, user: user, date: Date.new(2025, 11, 8), body: "Limelight Hotel")
      create(:entry, user: user, date: Date.new(2023, 11, 8), body: "A walk")
      user.update!(send_past_entry: false, plan: "PRO Forever", past_filter: "limelight")
      html, = deliver(nil)

      expect(html).to include(">1 entry</a> from this day in past years.")
    end

    it "counts only last year's when the account uses entries only from the past year" do
      create(:entry, user: user, date: Date.new(2025, 11, 8), body: "Limelight Hotel")
      create(:entry, user: user, date: Date.new(2023, 11, 8), body: "A walk")
      user.update!(send_past_entry: false, plan: "PRO Forever", way_back_past_entries: false)
      html, = deliver(nil)

      expect(html).to include(">1 entry</a> from this day in past years.")
    end

    it "tells a newer writer they'll rewind to past entries once they have a few" do
      Entry.where(user: user).where.not(id: past_entries.first(2).map(&:id)).delete_all
      html, text = deliver(nil)

      expect(html).to include("<b>Keep writing...once you have a few entries, you'll rewind to one of them here!</b>")
      expect(text).to include("Keep writing...once you have a few entries, you'll rewind to one of them here!")
      expect(html + text).not_to match(/blast from the past/i)
    end

    it "words dated tags like the app: lowercase \"in\" for a date after the entry" do
      allow(user).to receive(:is_pro?).and_return(true)
      user.original_hashtags.create!(tag: "Leo", date: Date.new(2016, 11, 5))
      user.original_hashtags.create!(tag: "Trip", date: Date.new(2025, 11, 15))
      # Nov 7 already has an entry (remembered), and a day holds one: give it these words.
      entry = remembered.tap { |e| e.update!(body: "Packing with #Leo for the #Trip") }

      html, text = deliver(entry)

      expect(text).to include("Tags: Leo (9 years, 2 days), Trip (in 1 week, 1 day)")
      expect(html).to include("<small>(in 1 week, 1 day)</small>")
      expect(html + text).not_to match(/since entry|from entry|\(In /)
    end
  end

  describe "#image_error" do
    it "goes to the writer alone" do
      entry = create(:entry)
      email = described_class.image_error(entry.user, entry, "single", ["The file was not an image."])

      expect(email.to).to eq([entry.user.email])
      expect(email.bcc).to be_blank
    end
  end
end
