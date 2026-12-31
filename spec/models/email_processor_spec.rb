require 'rails_helper'

describe EmailProcessor do
  include_context 'has all objects'

  describe "#process" do
    it "saves a reply without recording the writing prompt it quotes" do
      Inspiration.create!(category: "Question", body: "What surprised you today?")
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        from: { email: user.email },
        to: [{ token: user.user_key, host: ENV.fetch("SMTP_DOMAIN"), email: "#{user.user_key}@#{ENV.fetch('SMTP_DOMAIN')}" }],
        body: "A fox on the porch.\n\nWhat surprised you today?"
      )

      EmailProcessor.new(email).process
      expect(user.entries.reload.sole).to have_attributes(body: a_string_including("A fox on the porch."), inspiration_id: nil)
    end

    describe "after the posting address is reset" do
      let(:old_key) { user.user_key }

      before do
        old_key
        user.rotate_user_key!
        user.entries.destroy_all
        allow(Sentry).to receive(:capture_message)
      end

      def email_to(token, from:, spf: "Pass", body: "Hello")
        FactoryBot.build(
          :email,
          from: { email: from },
          to: [{ token: token, host: ENV['SMTP_DOMAIN'], email: "#{token}@#{ENV['SMTP_DOMAIN']}" }],
          headers: { "X-Mailgun-Spf" => spf },
          body: body
        )
      end

      it "ignores mail to the old address from anyone else, without alerting" do
        expect { EmailProcessor.new(email_to(old_key, from: "stranger@example.com")).process }
          .not_to change { [user.entries.reload.count, ActionMailer::Base.deliveries.size] }
        expect(Sentry).not_to have_received(:capture_message).with("Inbound entry not associated to user", anything)
      end

      %w[Pass Fail].each do |spf|
        it "doesn't save the account email's reply to the old address, and says so (SPF #{spf})" do
          journal = "Private journal line 9f3c that must not be mailed"
          email = email_to(old_key, from: user.email, spf: spf, body: journal)

          expect { EmailProcessor.new(email).process }.to change { ActionMailer::Base.deliveries.size }.by(1)
          expect(user.entries.reload).to be_empty
          expect(Sentry).to have_received(:capture_message).with("Inbound entry not associated to user", level: :warning)

          notice = ActionMailer::Base.deliveries.last
          body = notice.html_part.body.decoded + notice.text_part.body.decoded
          expect(notice.to).to eq([user.email])
          expect(notice.subject).to eq("Your Dabble Me entry was not saved")
          expect(body).not_to include(journal)
          expect(body).not_to include(old_key)
          expect(body).not_to include(user.user_key)
        end
      end

      it "saves an email sent to both the old address and the new one" do
        email = email_to(old_key, from: user.email)
        email.to += email_to(user.user_key, from: user.email).to

        EmailProcessor.new(email).process
        expect(user.entries.reload.count).to eq(1)
        expect(ActionMailer::Base.deliveries.map(&:subject)).not_to include("Your Dabble Me entry was not saved")
      end

      describe "entry-not-saved notice limits" do
        include ActiveSupport::Testing::TimeHelpers

        let(:cache) { ActiveSupport::Cache::MemoryStore.new }
        let(:notices) { -> { ActionMailer::Base.deliveries.count { |mail| mail.subject == "Your Dabble Me entry was not saved" } } }

        before { allow(Rails).to receive(:cache).and_return(cache) }

        def forged
          email_to(old_key, from: user.email, spf: "Fail")
        end

        it "sends one notice per account per day however many forged emails arrive" do
          expect { 3.times { EmailProcessor.new(forged).process } }.to change { notices.call }.by(1)

          travel(EmailProcessor::ENTRY_NOT_SAVED_COOLDOWN + 1.minute) do
            expect { EmailProcessor.new(forged).process }.to change { notices.call }.by(1)
          end
        end

        it "does not mail an account whose address has bounced" do
          user.update!(emails_bounced: 1)
          expect { EmailProcessor.new(forged).process }.not_to change { notices.call }
        end

        it "does not mail an account pending deletion" do
          user.update_column(:deleted_at, Time.current)
          expect { EmailProcessor.new(forged).process }.not_to change { notices.call }
        end
      end

      it "does not email a stranger who writes to the old address" do
        expect { EmailProcessor.new(email_to(old_key, from: "stranger@example.com", body: "Unsolicited note")).process }
          .not_to change { [user.entries.reload.count, ActionMailer::Base.deliveries.size] }
        expect(Sentry).not_to have_received(:capture_message).with("Inbound entry not associated to user", anything)
      end

      it "accepts mail to the new address" do
        expect { EmailProcessor.new(email_to(user.user_key, from: "other@example.com")).process }.to change { user.entries.reload.count }.by(1)
      end
    end

    it "fails for a retry, without the failed-entry email, when the day's entry was saved a moment before" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}" }],
        body: "Second email"
      )
      raced = nil
      calls = 0
      allow_any_instance_of(User).to receive(:existing_entry).and_wrap_original do |original, date|
        calls += 1
        # Another email saves the day's entry just after this one looked for it.
        if calls == 1
          raced = FactoryBot.create(:entry, user: user, date: Date.parse(date.to_s), body: "<p>First email</p>")
          next nil
        end
        original.call(date)
      end
      allow(UserMailer).to receive(:failed_entry)

      expect { EmailProcessor.new(email).process }.to raise_error(RuntimeError, /retry appends/)
      expect(user.entries.reload.count).to eq(1)
      expect(raced.reload.body).to eq("<p>First email</p>")
      expect(UserMailer).not_to have_received(:failed_entry)
    end

    it "fails for a retry when the database's one-a-day index catches the race" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}" }],
        body: "Second email"
      )
      raced = FactoryBot.create(:entry, user: user, date: Time.now.in_time_zone(user.send_timezone).to_date, body: "<p>First email</p>")
      # Both saves passed the validation's look; only the index stops the second.
      allow_any_instance_of(User).to receive(:existing_entry).and_return(nil)
      allow_any_instance_of(Entry).to receive(:one_entry_per_day)
      allow(UserMailer).to receive(:failed_entry)

      expect { EmailProcessor.new(email).process }.to raise_error(RuntimeError, /retry appends/)
      expect(user.entries.reload.count).to eq(1)
      expect(raced.reload.body).to eq("<p>First email</p>")
      expect(UserMailer).not_to have_received(:failed_entry)
    end

    describe "when Mailgun retries an email whose photo failed" do
      let(:today) { Time.now.in_time_zone(user.send_timezone).to_date }

      before do
        user.entries.destroy_all
        allow_any_instance_of(User).to receive(:is_pro?).and_return(true)
        allow_any_instance_of(EmailProcessor).to receive(:download_inline_image).and_return(Tempfile.new("photo"))
      end

      def photo_email(text, message_id)
        FactoryBot.build(
          :email,
          to: [{ token: user.user_key, host: ENV["SMTP_DOMAIN"], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}" }],
          subject: "Re: How was your day?",
          body: text,
          raw_body: text,
          headers: { "Message-ID" => message_id },
          vendor_specific: { stripped_html: "<p>#{text}</p><img src='https://example.com/a.png'>" }
        )
      end

      def photo_fails
        allow_any_instance_of(EmailProcessor).to receive(:attach_inline_images).and_raise(Net::ReadTimeout)
      end

      def photo_works
        @attached = 0
        allow_any_instance_of(EmailProcessor).to receive(:attach_inline_images) { @attached += 1 }
      end

      def send_email(...)
        EmailProcessor.new(photo_email(...)).process
      end

      def times_saved(text)
        user.entries.reload.sum { |entry| entry.body.scan(text).size }
      end

      it "adds the text to the day's entry once, and tries the photo again" do
        FactoryBot.create(:entry, user: user, date: today, body: "<p>Morning</p>")
        photo_fails
        2.times { expect { send_email("Evening", "<one@example.com>") }.to raise_error(Net::ReadTimeout) }
        photo_works
        send_email("Evening", "<one@example.com>")

        expect([times_saved("Morning"), times_saved("Evening"), @attached]).to eq([1, 1, 1])
      end

      it "still knows the email after another one was added in between" do
        FactoryBot.create(:entry, user: user, date: today, body: "<p>Morning</p>")
        photo_fails
        expect { send_email("Evening", "<one@example.com>") }.to raise_error(Net::ReadTimeout)
        photo_works
        send_email("Night", "<two@example.com>")
        send_email("Evening", "<one@example.com>")

        expect([times_saved("Evening"), times_saved("Night")]).to eq([1, 1])
      end

      it "doesn't repeat the email that started the entry" do
        # What a request timeout does: not a StandardError, so nothing here rescues it.
        allow_any_instance_of(EmailProcessor).to receive(:attach_inline_images).and_raise(Interrupt)
        expect { send_email("Evening", "<one@example.com>") }.to raise_error(Interrupt)
        photo_works
        send_email("Evening", "<one@example.com>")

        expect(times_saved("Evening")).to eq(1)
      end

      [Net::ReadTimeout, Excon::Error::Socket, Excon::Error::ServiceUnavailable, RedisClient::CannotConnectError].each do |error|
        it "tries a new entry's photo again after #{error}" do
          allow_any_instance_of(EmailProcessor).to receive(:attach_inline_images).and_raise(error.new("unreachable"))
          expect { send_email("Evening", "<one@example.com>") }.to raise_error(error)
          photo_works
          send_email("Evening", "<one@example.com>")

          expect([times_saved("Evening"), @attached]).to eq([1, 1])
          expect(user.reload.emails_received).to eq(1)
        end
      end

      it "keeps a new entry without its photo, and doesn't retry, when the photo itself is bad" do
        allow_any_instance_of(EmailProcessor).to receive(:attach_inline_images).and_raise(ArgumentError, "not a photo")
        send_email("Evening", "<one@example.com>")

        expect(times_saved("Evening")).to eq(1)
      end

      it "still adds the same words from a different email, and different words under a reused Message-ID" do
        photo_works
        send_email("Walked the dog", "<one@example.com>")
        send_email("Walked the dog", "<two@example.com>")
        send_email("Fed the cat", "<two@example.com>")

        expect([times_saved("Walked the dog"), times_saved("Fed the cat")]).to eq([2, 1])
      end

      it "keeps the email's headers when the first save fails for another reason" do
        photo_works
        calls = 0
        allow_any_instance_of(Entry).to receive(:strip_out_base64) { raise "hiccup" if (calls += 1) == 1 }
        send_email("Evening", "<one@example.com>")

        expect(user.entries.reload.first.original_email.dig("headers", "Message-ID")).to eq("<one@example.com>")
      end

      it "saves the text even when the email's headers can't be stored" do
        photo_works
        email = photo_email("It’s a café — naïve evening", "<one@example.com>")
        email.headers["X-Odd"] = "\xFF"

        EmailProcessor.new(email).process
        expect(times_saved("It’s a café — naïve evening")).to eq(1)
        expect(user.entries.first.original_email_body).to eq("It’s a café — naïve evening")
      end

      it "still adds emails without a Message-ID" do
        photo_works
        2.times { send_email("Walked the dog", nil) }

        expect(times_saved("Walked the dog")).to eq(2)
      end
    end

    describe "the day read from the subject" do
      include ActiveSupport::Testing::TimeHelpers

      around { |example| travel_to(Time.utc(2026, 12, 29, 19)) { example.run } }

      def day_saved_for(subject)
        user.entries.destroy_all
        email = FactoryBot.build(
          :email,
          to: [{ token: user.user_key, host: "test", email: "#{user.user_key}@test" }],
          subject: subject,
          body: "A week away"
        )
        EmailProcessor.new(email).process
        user.entries.reload.first.date.to_date
      end

      [
        "Dec 17-23 2026", "Dec 17-23", "Re: December 17th - 23rd, 2026", "Dec. 17 – 23 2026", "Dec 17 to 23",
        "Dec 17 & 18", "Dec 17-23 in Maine", "17-23 Dec 2026", "17 to 23 December", "Dec 17-Dec 23 2026", "Dec 17 - Jan 3"
      ].each do |subject|
        it "saves #{subject.inspect} under its first day" do
          expect(day_saved_for(subject)).to eq(Date.new(2026, 12, 17))
        end
      end

      it "leaves other subjects alone, and picks the nearest past year" do
        expect(day_saved_for("Re: It's Thursday, Dec 17. How was your day?")).to eq(Date.new(2026, 12, 17))
        expect(day_saved_for("Dec 17, 2024")).to eq(Date.new(2024, 12, 17))
        expect(day_saved_for("Dec 17 - 8pm dinner")).to eq(Date.new(2026, 12, 17))
        expect(day_saved_for("Jan 5-7")).to eq(Date.new(2026, 1, 5))
        expect(day_saved_for("Hello")).to eq(Date.new(2026, 12, 29))
      end

      it "doesn't take another number near the date for a day" do
        expect(day_saved_for("Day 3 - 17 Dec 2026")).to eq(Date.new(2026, 12, 17))
        ["Dec 5 - 10.5 miles", "Dec 5 - 10,000 steps", "Dec 5 - 10.30 dentist", "Dec 5 - 10  pm dentist"].each do |subject|
          expect(day_saved_for(subject)).to eq(Date.new(2026, 12, 5)), subject
        end
      end
    end

    describe "when an entry can't be saved" do
      let(:journal) { "Private journal line 7b2e that must not be mailed" }
      let(:email) do
        FactoryBot.build(
          :email,
          to: [{ token: user.user_key, host: ENV["SMTP_DOMAIN"], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}" }],
          subject: "Re: How was your day?",
          body: journal
        )
      end

      before { user.entries.destroy_all }

      def expect_notices_without_entry_text
        expect { EmailProcessor.new(email).process }
          .to raise_error(RuntimeError, "Failed entry")
          .and change { ActionMailer::Base.deliveries.size }.by(2)

        notice = ActionMailer::Base.deliveries.last
        expect(notice.to).to eq(["hello@#{ENV['MAIN_DOMAIN']}"])
        [notice.html_part, notice.text_part].each do |part|
          expect(part.body.decoded).to include(user.email, "Entry was refused")
          expect(part.body.decoded).not_to include("How was your day?")
        end
        expect(ActionMailer::Base.deliveries.last(2).map(&:to)).to eq([[user.email], notice.to])
        expect(ActionMailer::Base.deliveries.last(2).map(&:to_s).join).not_to include("7b2e")
      end

      it "tells support about a new entry without its text" do
        allow_any_instance_of(Entry).to receive(:date_from_1900) { |entry| entry.errors.add(:base, "Entry was refused") }

        expect_notices_without_entry_text
      end

      it "tells support about an addition to a day's entry without its text" do
        today = Time.now.in_time_zone(user.send_timezone).to_date
        FactoryBot.create(:entry, user: user, date: today, body: "<p>Earlier 7b2e</p>")
        allow_any_instance_of(Entry).to receive(:save).and_wrap_original do |original, *args|
          original.receiver.errors.add(:base, "Entry was refused")
          false
        end

        expect_notices_without_entry_text
      end

      describe "telling the writer" do
        let(:cache) { ActiveSupport::Cache::MemoryStore.new }

        before do
          ActionMailer::Base.deliveries.clear
          allow(Rails).to receive(:cache).and_return(cache)
          allow_any_instance_of(Entry).to receive(:date_from_1900) { |entry| entry.errors.add(:base, "Entry was refused") }
        end

        def writer_notices
          ActionMailer::Base.deliveries.select { |mail| mail.subject == "Your Dabble Me entry didn't save" }
        end

        def fail_email(message_id)
          email.headers = { "Message-ID" => message_id }
          expect { EmailProcessor.new(email).process }.to raise_error(RuntimeError, "Failed entry")
        end

        it "sends one notice per email, however often Mailgun retries it" do
          3.times { fail_email("<one@example.com>") }
          expect(writer_notices.size).to eq(1)
          expect(writer_notices.first.to).to eq([user.email])
          expect(writer_notices.first.to_s).to include("Entry was refused")
          expect(writer_notices.first.to_s).not_to include("7b2e")

          fail_email("<two@example.com>")
          expect(writer_notices.size).to eq(2)
        end

        it "stops after a few a day, and never repeats the subject" do
          email.subject = "1 Jan 1800 visit spam.example"
          5.times { |n| fail_email("<#{n}@example.com>") }

          expect(writer_notices.size).to eq(EmailProcessor::ENTRY_FAILED_DAILY_LIMIT)
          expect(writer_notices.map(&:to_s).join).not_to include("spam.example")
        end

        # The text is in the journal by then; asking for it again would double it.
        it "stays silent when the text saved and only its photo was refused" do
          allow_any_instance_of(Entry).to receive(:date_from_1900)
          allow_any_instance_of(User).to receive(:is_pro?).and_return(true)
          email.vendor_specific = { stripped_html: "<p>#{journal}</p><img src='https://example.com/a.png'>" }
          allow_any_instance_of(EmailProcessor).to receive(:download_inline_image).and_return(Tempfile.new("photo"))
          allow_any_instance_of(EmailProcessor).to receive(:attach_inline_images) do
            allow_any_instance_of(Entry).to receive(:save).and_return(false)
          end

          fail_email("<new@example.com>")
          expect(user.entries.reload.first.body).to include("7b2e")

          allow_any_instance_of(Entry).to receive(:save).and_call_original
          fail_email("<existing@example.com>")
          expect(user.entries.reload.first.body.scan("7b2e").size).to eq(2)
          expect(writer_notices).to be_empty
        end

        # These raise instead of failing validation, so Mailgun retries quietly.
        [ActiveRecord::ConnectionFailed, Net::ReadTimeout].each do |error|
          it "stays silent on #{error}, which a retry can fix" do
            email.raw_body = journal
            allow_any_instance_of(Entry).to receive(:date_from_1900)
            allow_any_instance_of(Entry).to receive(:set_word_count).and_raise(error)

            expect { EmailProcessor.new(email).process }.to raise_error(error)
            FactoryBot.build(:entry, user: user, date: Time.now.in_time_zone(user.send_timezone).to_date).tap do |entry|
              allow_any_instance_of(User).to receive(:existing_entry).and_return(entry)
            end
            expect { EmailProcessor.new(email).process }.to raise_error(error)
            expect(ActionMailer::Base.deliveries).to be_empty
          end
        end

        it "does not mail an account that bounces or is being deleted" do
          user.update!(emails_bounced: 1)
          fail_email("<one@example.com>")
          user.update_columns(emails_bounced: 0, deleted_at: Time.current)
          fail_email("<two@example.com>")
          expect(writer_notices).to be_empty
        end

        it "still tells support when the writer's notice can't be sent, and tries again on the retry" do
          allow(UserMailer).to receive(:entry_failed).and_raise(Net::ReadTimeout)
          fail_email("<one@example.com>")
          expect(ActionMailer::Base.deliveries.map(&:to)).to eq([["hello@#{ENV['MAIN_DOMAIN']}"]])

          allow(UserMailer).to receive(:entry_failed).and_call_original
          fail_email("<one@example.com>")
          expect(writer_notices.size).to eq(1)
        end
      end
    end

    it "creates an entry based on the email token" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "I am great"
      )

      EmailProcessor.new(email).process
      expect(user.entries.reload.first.body).to eq("I am great")
    end

    describe "accents and other characters" do
      before do
        user.entries.destroy_all
        allow_any_instance_of(User).to receive(:is_pro?).and_return(false)
        allow_any_instance_of(User).to receive(:is_free?).and_return(true)
      end

      def saved_body(text)
        email = FactoryBot.build(
          :email,
          to: [{ token: user.user_key, host: ENV["SMTP_DOMAIN"], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}" }],
          body: text,
          raw_body: text
        )
        EmailProcessor.new(email).process
        user.entries.reload.first.body
      end

      # The first two are short enough that guessing their encoding got it wrong.
      ["Evening at the café", "Heute war ein schöner Tag und ich bin müde", "It’s a good day 😊", "今日はいい日だった"].each do |text|
        it "saves #{text.inspect} as written" do
          expect(saved_body(text)).to include(text)
        end
      end
    end

    it "drops email sent to the retired AI address instead of saving it" do
      user.entries.destroy_all
      allow(Sentry).to receive(:capture_message)
      ai_host = "ai.#{ENV['MAIN_DOMAIN']}"
      email = FactoryBot.build(
        :email,
        from: { email: user.email },
        to: [{ token: user.user_key, host: ai_host, email: "#{user.user_key}@#{ai_host}" }],
        body: "Replying to the AI"
      )

      EmailProcessor.new(email).process

      expect(user.entries.reload).to be_empty
      expect(Sentry).to have_received(:capture_message).with("Dropped inbound email sent to the retired AI address", level: :info)
    end

    it "saves an email sent to both the AI address and the normal one, without an AI reply" do
      user.entries.destroy_all
      ai_host = "ai.#{ENV['MAIN_DOMAIN']}"
      email = FactoryBot.build(
        :email,
        to: [
          { token: user.user_key, host: ai_host, email: "#{user.user_key}@#{ai_host}" },
          { token: user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}" }
        ],
        body: "I am great"
      )

      EmailProcessor.new(email).process

      expect(user.entries.reload.first.body).to eq("I am great")
    end

    it "doesn't save an email to an unknown address, even from an account's email" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        from: { email: user.email },
        to: [{ token: "WRONG", host: ENV["SMTP_DOMAIN"], email: "WRONG@#{ENV['SMTP_DOMAIN']}" }],
        body: "I am great"
      )

      EmailProcessor.new(email).process
      expect(user.entries.reload).to be_empty
    end

    it "saves an email whose posting address was typed in capitals" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: user.user_key.upcase, host: ENV["SMTP_DOMAIN"], email: "#{user.user_key.upcase}@#{ENV['SMTP_DOMAIN']}" }],
        body: "I am great"
      )

      EmailProcessor.new(email).process
      expect(user.entries.reload.first.body).to eq("I am great")
    end

    describe "when the posting address is only where the email was delivered (Bcc or an auto-forward)" do
      def bcc_email(from)
        FactoryBot.build(
          :email,
          from: { email: from },
          to: [{ token: "friend", host: "example.com", email: "friend@example.com" }],
          body: "I am great",
          vendor_specific: { envelope_recipients: ["#{user.user_key}@#{ENV['SMTP_DOMAIN']}"] }
        )
      end

      before { user.entries.destroy_all }

      it "saves it from the account's email" do
        EmailProcessor.new(bcc_email(user.email)).process
        expect(user.entries.reload.first.body).to eq("I am great")
      end

      it "doesn't save it from anyone else, tell them, or log the address" do
        other = FactoryBot.create(:user)
        ActionMailer::Base.deliveries.clear
        allow(Rails.logger).to receive(:info)
        allow(Sentry).to receive(:set_user)
        ["stranger@example.com", other.email].each { |from| EmailProcessor.new(bcc_email(from)).process }

        expect(user.entries.reload).to be_empty
        expect(ActionMailer::Base.deliveries).to be_empty
        expect(Sentry).not_to have_received(:set_user)
        expect(Rails.logger).not_to have_received(:info).with(a_string_including(user.user_key))
      end
    end

    it "creates an more complex entry based on the email token for free user" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "I am great\n\nHere's a link: <a href=\"https://www.google.com\" target=\"_blank\">https://www.google.com</a>"
      )

      EmailProcessor.new(email).process
      expect(user.entries.reload.first.body).to eq("I am great<br><br>Here's a link: https://www.google.com")
    end

    it "creates an more complex HTML entry based on the email token for paid user" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "I am great\n\nHere's a link: https://www.google.com",
        vendor_specific: {
          stripped_html: "<p>I am great</p>\n\n<p>Here's a link: <a href=\"https://www.google.com\">https://www.google.com</a></p>"
        }
      )

      EmailProcessor.new(email).process
      expect(paid_user.entries.reload.first.body).to eq("<p>I am great</p><p>Here's a link: <a href=\"https://www.google.com\" target=\"_blank\">https://www.google.com</a></p>")
    end

    it "preserves a trailing Gmail-authored indentation block" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "First paragraph\n\n> Second intentionally indented paragraph",
        raw_html: '<div dir="ltr"><div>First paragraph</div><blockquote style="margin:0 0 0 40px;border:none;padding:0"><div>Second intentionally indented paragraph</div></blockquote></div>',
        vendor_specific: {
          stripped_html: '<div>First paragraph</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq(
        '<div><div>First paragraph</div><blockquote><div>Second intentionally indented paragraph</div></blockquote></div>'
      )
    end

    it "preserves trailing Gmail-authored indentation for a free user as plain formatting" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "First paragraph\n\n> Second intentionally indented paragraph",
        raw_html: '<div dir="ltr"><div>First paragraph</div><blockquote style="margin:0 0 0 40px;border:none;padding:0"><div>Second intentionally indented paragraph</div></blockquote></div><div class="gmail_quote"><div>On Aug 2, 2026, Dabble Me wrote:</div><blockquote><div>Actual quoted history</div></blockquote></div>',
        vendor_specific: {
          stripped_html: '<div>First paragraph</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(user.entries.reload.first.body).to eq(
        'First paragraph<br><br>Second intentionally indented paragraph'
      )
    end

    it "preserves a whole Gmail-authored indented entry with multiple quote lines" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "> First indented paragraph\n>\n> Second indented paragraph",
        raw_html: '<blockquote style="margin:0 0 0 40px;border:none;padding:0"><div>First indented paragraph</div><div><br></div><div>Second indented paragraph</div></blockquote>',
        vendor_specific: {
          stripped_html: nil
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq(
        '<blockquote><div>First indented paragraph</div><br><div>Second indented paragraph</div></blockquote>'
      )
    end

    it "preserves normal text after a Gmail-authored indentation block" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Before indentation\n\n> Intentionally indented\n\nAfter indentation",
        raw_html: '<div dir="ltr"><div>Before indentation</div><blockquote style="margin:0 0 0 40px;border:none;padding:0"><div>Intentionally indented</div></blockquote><div>After indentation</div></div>',
        vendor_specific: {
          stripped_html: '<div>Before indentation</div><div>After indentation</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq(
        '<div><div>Before indentation</div><blockquote><div>Intentionally indented</div></blockquote><div>After indentation</div></div>'
      )
    end

    it "preserves authored indentation while excluding actual Gmail quote history" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "First paragraph\n\n> Authored indentation",
        raw_html: '<div dir="ltr"><div>First paragraph</div><blockquote style="margin:0 0 0 40px;border:none;padding:0"><div>Authored indentation</div></blockquote></div><div class="gmail_quote"><div>On Aug 2, 2026, Dabble Me wrote:</div><blockquote><div>Actual quoted history</div></blockquote></div>',
        vendor_specific: {
          stripped_html: '<div>First paragraph</div>'
        }
      )

      EmailProcessor.new(email).process

      saved_body = paid_user.entries.reload.first.body
      expect(saved_body).to eq(
        '<div><div>First paragraph</div><blockquote><div>Authored indentation</div></blockquote></div>'
      )
      expect(saved_body).not_to include('Actual quoted history')
      expect(saved_body).not_to include('Dabble Me wrote')
    end

    it "rejects a generic raw quote when an attribution reveals quoted history" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "New response\n\n> Previous entry",
        raw_html: '<div>New response</div><div>On Aug 2, 2026, Someone wrote:</div><blockquote><div>Previous entry</div></blockquote>',
        vendor_specific: {
          stripped_html: '<div>New response</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq('<div>New response</div>')
    end

    it "falls back safely when raw indentation HTML contains active content" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "First paragraph\n\n> Second paragraph",
        raw_html: '<div>First paragraph</div><blockquote style="margin:0 0 0 40px;border:none;padding:0" onclick="alert(1)"><div>Second paragraph</div></blockquote>',
        vendor_specific: {
          stripped_html: '<div>First paragraph</div>'
        }
      )

      EmailProcessor.new(email).process

      saved_body = paid_user.entries.reload.first.body
      expect(saved_body).to eq('<div>First paragraph</div>')
      expect(saved_body).not_to include('onclick')
    end

    it "falls back safely when raw indentation text does not match the Griddler body" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "First paragraph\n\n> Expected second paragraph",
        raw_html: '<div>First paragraph</div><blockquote style="margin:0 0 0 40px;border:none;padding:0"><div>Different second paragraph</div></blockquote>',
        vendor_specific: {
          stripped_html: '<div>First paragraph</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq('<div>First paragraph</div>')
    end

    it "keeps the complete plain fallback for #144 malformed authored content inside .gmail_quote" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "FIRST PARAGRAPH\n\nSECOND PARAGRAPH\n\nTHIRD PARAGRAPH with NBSP\n\nFOURTH PARAGRAPH with NBSP",
        raw_html: '<div dir="ltr"><div>FIRST PARAGRAPH<br><div class="gmail_quote"><div dir="ltr"><div class="gmail_quote"><div dir="ltr"><div><br></div><div>SECOND PARAGRAPH</div><div><br></div><div>THIRD PARAGRAPH with&nbsp;NBSP</div><div><br></div><div>FOURTH PARAGRAPH with&nbsp;NBSP</div></div></div></div></div></div><div><div dir="ltr" class="gmail_signature" data-smartmail="gmail_signature"><div dir="ltr"><div><br>--<br></div><div><b>Paul Arterburn</b></div></div></div></div></div>',
        vendor_specific: {
          stripped_html: '<div><div>FIRST PARAGRAPH</div></div>'
        }
      )

      EmailProcessor.new(email).process

      saved_body = paid_user.entries.reload.first.body
      expect(saved_body).to eq(
        '<div>FIRST PARAGRAPH<br><br>SECOND PARAGRAPH<br><br>THIRD PARAGRAPH with NBSP<br><br>FOURTH PARAGRAPH with NBSP</div>'
      )
      expect(saved_body.scan('<br><br>').size).to eq(3)
      expect(saved_body).not_to include('Paul Arterburn')
    end

    it "prefers complete stripped HTML for a normal paid entry" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Complete rich reply",
        raw_html: "<div>Complete rich reply</div>",
        vendor_specific: {
          stripped_html: "<div>Complete <strong>rich</strong> reply</div>"
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq("<div>Complete <strong>rich</strong> reply</div>")
    end

    it "rejects raw HTML with quoted history and preserves the complete plain reply" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "FIRST PARAGRAPH\n\nSECOND PARAGRAPH",
        raw_html: '<div>FIRST PARAGRAPH</div><div>SECOND PARAGRAPH</div><blockquote>QUOTED HISTORY</blockquote>',
        vendor_specific: {
          stripped_html: '<div>FIRST PARAGRAPH</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq("<div>FIRST PARAGRAPH<br><br>SECOND PARAGRAPH</div>")
    end

    it "does not fall back to raw HTML when stripped HTML is truncated" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "FIRST PARAGRAPH\n\nSECOND PARAGRAPH",
        raw_html: '<div><strong>FIRST PARAGRAPH</strong></div><div>SECOND PARAGRAPH</div>',
        vendor_specific: {
          stripped_html: '<div>FIRST PARAGRAPH</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq("<div>FIRST PARAGRAPH<br><br>SECOND PARAGRAPH</div>")
    end

    it "preserves the complete plain reply when raw HTML is unavailable" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "FIRST PARAGRAPH\n\nSECOND PARAGRAPH",
        vendor_specific: {
          stripped_html: '<div>FIRST PARAGRAPH</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq("<div>FIRST PARAGRAPH<br><br>SECOND PARAGRAPH</div>")
    end

    it "drops a remote <img> written as raw HTML in a plain-text email" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Dear diary\n\n<img src=\"https://tracker.example.com/open.gif\" width=\"1\" height=\"1\">Today was good",
        vendor_specific: {}
      )

      EmailProcessor.new(email).process

      body = paid_user.entries.reload.first.body
      expect(body).not_to include("<img")
      expect(body).not_to include("tracker.example.com")
      expect(body).to include("Dear diary")
      expect(body).to include("Today was good")
    end

    it "drops remote <img> tags from an HTML email body even when the image is too small to keep" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Today was good",
        vendor_specific: {
          stripped_html: '<div>Today was good<img src="https://tracker.example.com/open.gif" width="1" height="1"></div>'
        }
      )
      allow(SafeRemoteFetch).to receive(:fetch).and_return(nil)

      EmailProcessor.new(email).process

      body = paid_user.entries.reload.first.body
      expect(body).not_to include("<img")
      expect(body).not_to include("tracker.example.com")
    end

    it "preserves blank lines between HTML email paragraphs" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Blah blah blah. Blah blah.\n\nBlah blah blah. Blah!",
        vendor_specific: {
          stripped_html: "<div>Blah blah blah. Blah blah.</div><div><br></div><div>Blah blah blah. Blah!</div>"
        }
      )

      EmailProcessor.new(email).process
      expect(paid_user.entries.reload.first.body).to eq("<div>Blah blah blah. Blah blah.</div><br><div>Blah blah blah. Blah!</div>")
    end

    it "stores consistent separators from mixed Gmail paragraph markup" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "First paragraph\n\nSecond paragraph\n\nThird paragraph. Lorem ipsum\n\nFourth paragraph. Lorem ipsum",
        vendor_specific: {
          stripped_html: '<div>First paragraph<br></div><div>Second paragraph</div><div><br></div><div>Third paragraph.&nbsp;Lorem ipsum</div><div><br></div><div>Fourth paragraph.&nbsp;Lorem ipsum</div>'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.body).to eq(
        '<div>First paragraph</div><br><div>Second paragraph</div><br><div>Third paragraph.&nbsp;Lorem ipsum</div><br><div>Fourth paragraph.&nbsp;Lorem ipsum</div>'
      )
    end

    it "removes a trailing em-dash separator followed by a signature line" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Today was good",
        vendor_specific: {
          stripped_html: "<div>Today was good</div><div>—</div><div>Someone here</div>"
        }
      )

      EmailProcessor.new(email).process
      expect(paid_user.entries.reload.first.body).to eq("<div>Today was good</div>")
    end

    it "removes a trailing em-dash separator followed by a signature line from free plain text email" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Today was good\n\n—\n\nSomeone here"
      )

      EmailProcessor.new(email).process
      expect(user.entries.reload.first.body).to eq("Today was good")
    end

    it "removes a trailing Sent from my iPhone signature from paid html email" do
      paid_user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Today was good",
        vendor_specific: {
          stripped_html: "<div>Today was good</div><div>Sent from my iPhone</div>"
        }
      )

      EmailProcessor.new(email).process
      expect(paid_user.entries.reload.first.body).to eq("<div>Today was good</div>")
    end

    it "removes a trailing Sent from my iPhone signature from free plain text email" do
      user.entries.destroy_all
      email = FactoryBot.build(
        :email,
        to: [{ token: user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Today was good\n\nSent from my iPhone"
      )

      EmailProcessor.new(email).process
      expect(user.entries.reload.first.body).to eq("Today was good")
    end

    it "ignores inline images hosted on wisestamp.com or ytimg.com" do
      paid_user.entries.destroy_all
      expect(FastImage).not_to receive(:type)

      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}"}],
        body: "Today was good",
        vendor_specific: {
          stripped_html: '<div>Today was good</div><img src="https://image.wisestamp.com/sig.png"><img src="https://i.ytimg.com/vi/abc123/hqdefault.jpg">'
        }
      )

      EmailProcessor.new(email).process
      expect(paid_user.entries.reload.first.image.file).to be_blank
    end

    describe "images ignored for the user" do
      let(:logo_bytes) { signature_logo.pngsave_buffer }
      let(:photo) { uploaded_image(jpeg_bytes(photo_like(1)), filename: "IMG_1234.jpg") }

      before { paid_user.entries.destroy_all }

      def add_rule(kind, value)
        IgnoredEmailImage.new(user: paid_user, kind: kind).tap { |rule| rule.value = value }.save!
      end

      def email_with(attachments: [], html: nil)
        FactoryBot.build(
          :email,
          to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}" }],
          body: "Today was good",
          attachments: attachments,
          vendor_specific: { stripped_html: html }
        )
      end

      def process(email)
        EmailProcessor.new(email).tap do |processor|
          allow(processor).to receive(:process_single_image)
          processor.process
        end
      end

      it "skips an attachment that looks like an ignored image, even renamed, and keeps the photo" do
        # The rule was made from the copy saved on an earlier entry.
        allow(CollageGenerator).to receive(:fetch).and_return(stored_copy(logo_bytes))
        add_rule("image", "https://d10r8m94hrfowu.cloudfront.net/#{paid_user.image_key}/2026-09-20/sig.jpg")
        logo = uploaded_image(logo_bytes, filename: "image002.png", content_type: "image/png")
        allow(ImageCollageJob).to receive(:perform_later_for_mailgun)

        processor = process(email_with(attachments: [logo, photo]))

        expect(processor).to have_received(:process_single_image).with(kind_of(Entry), photo)
        expect(ImageCollageJob).not_to have_received(:perform_later_for_mailgun)
      end

      it "skips an attachment by filename and keeps an untyped photo" do
        add_rule("filename", "b_logo.png")
        named = uploaded_image(logo_bytes, filename: "B_Logo.png", content_type: "image/png")
        untyped = uploaded_image(jpeg_bytes(photo_like(2)), filename: "attachment", content_type: "application/octet-stream")

        processor = process(email_with(attachments: [named, untyped]))

        expect(processor).to have_received(:process_single_image).with(kind_of(Entry), untyped)
      end

      it "still saves attachments for a user without rules" do
        logo = uploaded_image(logo_bytes, filename: "B_Logo.png", content_type: "image/png")

        processor = process(email_with(attachments: [logo]))

        expect(processor).to have_received(:process_single_image).with(kind_of(Entry), logo)
      end

      it "skips inline images by URL or by likeness without remote_image_url" do
        add_rule("filename", "cdn.example.com/signature/")
        allow(CollageGenerator).to receive(:fetch).and_return(stored_copy(logo_bytes))
        add_rule("image", "https://d10r8m94hrfowu.cloudfront.net/#{paid_user.image_key}/2026-09-20/sig.jpg")
        allow_any_instance_of(EmailProcessor).to receive(:safe_inline_image_url?).and_return(true)
        allow(SafeRemoteFetch).to receive(:fetch).and_return(
          SafeRemoteFetch::Result.new(body: logo_bytes, content_type: "image/png", final_url: "https://mail.example.com/inline/abc123")
        )
        expect_any_instance_of(Entry).not_to receive(:remote_image_url=)

        process(email_with(html: '<div>Today was good</div><img src="https://cdn.example.com/signature/logo.png"><img src="https://mail.example.com/inline/abc123">'))

        expect(SafeRemoteFetch).to have_received(:fetch).with("https://mail.example.com/inline/abc123", hash_including(:https_only))
        expect(SafeRemoteFetch).not_to have_received(:fetch).with(a_string_including("signature"), anything)
        expect(paid_user.entries.reload.first.image.file).to be_blank
      end
    end

    it "ignores local filesystem paths and private/internal IPs in inline <img> tags" do
      paid_user.entries.destroy_all
      expect(FastImage).not_to receive(:type)

      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}" }],
        body: "Today was good",
        vendor_specific: {
          stripped_html: '<div>Today was good</div><img src="/etc/passwd"><img src="http://169.254.169.254/latest/meta-data"><img src="http://192.168.1.1/router.png">'
        }
      )

      EmailProcessor.new(email).process
      expect(paid_user.entries.reload.first.image.file).to be_blank
    end

    it "rejects an inline image when a redirect leaves the public internet" do
      paid_user.entries.destroy_all
      allow(Resolv).to receive(:getaddresses).and_call_original
      allow(Resolv).to receive(:getaddresses).with("images.example.com").and_return(["93.184.216.34"])
      stub_request(:get, "https://images.example.com/photo.jpg").to_return(
        status: 302,
        headers: { "Location" => "http://169.254.169.254/latest/meta-data" }
      )
      expect_any_instance_of(Entry).not_to receive(:remote_image_url=)
      expect(URI).not_to receive(:open)

      email = FactoryBot.build(
        :email,
        to: [{ token: paid_user.user_key, host: ENV['SMTP_DOMAIN'], email: "#{paid_user.user_key}@#{ENV['SMTP_DOMAIN']}" }],
        body: "Today was good",
        vendor_specific: {
          stripped_html: '<div>Today was good</div><img src="https://images.example.com/photo.jpg">'
        }
      )

      EmailProcessor.new(email).process

      expect(paid_user.entries.reload.first.image.file).to be_blank
      expect(a_request(:get, %r{169\.254\.169\.254})).not_to have_been_made
    end
  end

  describe '#compose_inline_image' do
    it "composes eight inline images first, then merges the existing photo" do
      processor = described_class.allocate
      processor.instance_variable_set(:@user, paid_user)
      files = Array.new(CollageGenerator::MAX_IMAGES) { |index| instance_double(Tempfile, path: "/tmp/inline-#{index}.jpg") }
      staged = instance_double(Tempfile, path: "/tmp/staged.jpg")
      merged = instance_double(Tempfile, path: "/tmp/merged.jpg")
      existing = "https://cdn.example.com/existing.jpg"
      calls = []
      allow(CollageGenerator).to receive(:new) do |urls:, keep: nil, **|
        calls << [urls, keep]
        instance_double(CollageGenerator, tempfile: keep ? merged : staged, skipped: 0)
      end

      image, type, extras = processor.send(:compose_inline_image, files, existing)

      expect(calls).to eq([[files.map(&:path), nil], [["/tmp/staged.jpg"], existing]])
      expect(image).to eq(merged)
      expect(type).to eq("image/jpeg")
      expect(extras).to eq([staged, merged])
    end
  end

  describe '#attach_inline_images' do
    it "leaves the entry's photo alone and hands off to the collage job when that photo can't be loaded" do
      processor = described_class.allocate
      processor.instance_variable_set(:@user, paid_user)
      file = Tempfile.new(["inline", ".jpg"], binmode: true)
      file.write(jpeg_bytes(photo_like(1)))
      file.rewind
      allow(SafeRemoteFetch).to receive(:fetch).and_return(SafeRemoteFetch::Result.new(error: :http_error))
      allow(UploadToS3).to receive(:new).and_return(instance_double(UploadToS3, call: double(public_url: "https://owned.example/new.jpg")))
      allow(ImageCollageJob).to receive(:perform_later)
      expect(paid_entry).not_to receive(:image=)

      processor.send(:attach_inline_images, paid_entry, [file], existing_url: "https://cdn.example.com/old.jpg")

      expect(ImageCollageJob).to have_received(:perform_later).with(paid_entry.id, urls: ["https://owned.example/new.jpg"])
      expect(file).to be_closed
    end

    it "tells the writer when the new photo can't be read, and leaves the entry's own alone" do
      processor = described_class.allocate
      processor.instance_variable_set(:@user, paid_user)
      file = Tempfile.new(["inline", ".jpg"], binmode: true)
      file.write("not a photo")
      file.rewind
      stub_stored_photos
      paid_entry.update_columns(image: "old.jpg")
      paid_entry.reload
      photo = jpeg_bytes(photo_like(1))
      allow(SafeRemoteFetch).to receive(:fetch).and_return(SafeRemoteFetch::Result.new(body: photo, content_length: photo.bytesize))

      processor.send(:attach_inline_images, paid_entry, [file], existing_url: "https://cdn.example.com/old.jpg")

      expect(paid_entry.reload[:image]).to eq("old.jpg")
      expect(paid_entry.image_error).to include("couldn't read one of the photos")
    end

    it "joins a photo that was saved while this one was being prepared" do
      processor = described_class.allocate
      processor.instance_variable_set(:@user, paid_user)
      file = Tempfile.new(["inline", ".jpg"], binmode: true)
      file.write(jpeg_bytes(photo_like(1)))
      file.rewind
      stub_stored_photos
      allow(UploadToS3).to receive(:new).and_return(instance_double(UploadToS3, call: double(public_url: "https://owned.example/new.jpg")))
      allow(ImageCollageJob).to receive(:perform_later)
      paid_entry
      Entry.where(id: paid_entry.id).update_all(image: "other.jpg")

      processor.send(:attach_inline_images, paid_entry, [file])

      expect(paid_entry.reload[:image]).to eq("other.jpg")
      expect(ImageCollageJob).to have_received(:perform_later).with(paid_entry.id, urls: ["https://owned.example/new.jpg"])
    end
  end

  describe '#ignored_attachment_domain?' do
    subject(:processor) { described_class.allocate }

    it 'matches wisestamp.com and ytimg.com hosts and subdomains' do
      expect(processor.send(:ignored_attachment_domain?, 'https://image.wisestamp.com/sig.png')).to eq(true)
      expect(processor.send(:ignored_attachment_domain?, 'https://i.ytimg.com/vi/abc123/hqdefault.jpg')).to eq(true)
      expect(processor.send(:ignored_attachment_domain?, 'https://photos.example.com/day.jpg')).to eq(false)
      expect(processor.send(:ignored_attachment_domain?, nil)).to eq(false)
    end
  end

  describe '#trim_reply' do
    subject(:processor) { described_class.allocate }

    def trim(text)
      processor.send(:trim_reply, text)
    end

    def elapsed
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    end

    it 'still trims the quoted reply from an ordinary email' do
      body = "Today was good.\n\nOn Mon, Nov 30, 2026 at 9:00 AM Dabble Me <hello@dabble.me> wrote:\n> How was your day?\n"

      expect(trim(body)).to eq('Today was good.')
    end

    it 'leaves the text it was given unchanged' do
      body = "Line one\r\nLine two\r\n"

      trim(body)

      expect(body).to eq("Line one\r\nLine two\r\n")
    end

    it 'keeps the text as it came when trimming runs past its time budget' do
      stub_const('EmailProcessor::TRIM_BUDGET', 0.05.seconds)
      allow(EmailReplyTrimmer).to receive(:trim) { sleep 1 }

      result = nil
      expect(elapsed { result = trim("Entry text\n") }).to be < 0.5
      expect(result).to eq("Entry text\n")
    end

    it 'stops trimming that is busy matching when the budget runs out' do
      stub_const('EmailProcessor::TRIM_BUDGET', 0.1.seconds)
      haystack = 'a' * 100_000
      allow(EmailReplyTrimmer).to receive(:trim) do
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        haystack.match?(/a*b/) until Process.clock_gettime(Process::CLOCK_MONOTONIC) - started > 3
      end

      result = nil
      expect(elapsed { result = trim("Entry text\n") }).to be < 1
      expect(result).to eq("Entry text\n")
    end
  end

  describe '#clean_html_version' do
    subject(:clean_html) { described_class.allocate }

    def clean(html)
      clean_html.send(:clean_html_version, html)
    end

    it 'does not turn source formatting whitespace between blocks into breaks' do
      html = "<div>First</div>\n\n<div>Second</div>\n<p>Third</p>"

      expect(clean(html)).to eq('<div>First</div><div>Second</div><p>Third</p>')
    end

    it 'turns authored newlines inside text into breaks' do
      expect(clean("<div>First\nSecond\\nThird</div>")).to eq('<div>First<br>Second<br>Third</div>')
    end

    it 'collapses internal empty block runs to one blank line' do
      html = '<div>First</div><div><br></div><p>&nbsp;</p><div>Second</div>'

      expect(clean(html)).to eq('<div>First</div><br><div>Second</div>')
    end

    it 'normalizes mixed Gmail paragraph separators to one blank line' do
      html = '<div>First paragraph<br></div><div>Second paragraph</div><div><br></div><div>Third paragraph.&nbsp;Lorem ipsum</div><div><br></div><div>Fourth paragraph.&nbsp;Lorem ipsum</div>'

      expect(clean(html)).to eq('<div>First paragraph</div><br><div>Second paragraph</div><br><div>Third paragraph.&nbsp;Lorem ipsum</div><br><div>Fourth paragraph.&nbsp;Lorem ipsum</div>')
    end

    describe 'paragraph separator variants' do
      {
        'a trailing break in the preceding block' => [
          '<div>First<br></div><div>Second</div>',
          '<div>First</div><br><div>Second</div>'
        ],
        'a leading break in the following block' => [
          '<div>First</div><div><br>Second</div>',
          '<div>First</div><br><div>Second</div>'
        ],
        'an explicit break between blocks' => [
          '<div>First</div><br><div>Second</div>',
          '<div>First</div><br><div>Second</div>'
        ],
        'an empty div between blocks' => [
          '<div>First</div><div><br></div><div>Second</div>',
          '<div>First</div><br><div>Second</div>'
        ],
        'an NBSP-only paragraph between blocks' => [
          '<div>First</div><p>&nbsp;</p><div>Second</div>',
          '<div>First</div><br><div>Second</div>'
        ],
        'duplicate trailing and empty-block separators' => [
          '<div>First<br></div><div><br></div><div>Second</div>',
          '<div>First</div><br><div>Second</div>'
        ],
        'multiple trailing breaks' => [
          '<div>First<br><br></div><div>Second</div>',
          '<div>First</div><br><div>Second</div>'
        ],
        'multiple consecutive empty blocks' => [
          '<div>First</div><div><br></div><p>&nbsp;</p><div><br></div><div>Second</div>',
          '<div>First</div><br><div>Second</div>'
        ]
      }.each do |description, (html, expected)|
        it "normalizes #{description} to exactly one blank line" do
          expect(clean(html)).to eq(expected)
        end
      end

      it 'normalizes separators inside a Gmail wrapper' do
        html = '<div><div>First<br></div><div>Second</div><div><br></div><div>Third</div></div>'

        expect(clean(html)).to eq('<div><div>First</div><br><div>Second</div><br><div>Third</div></div>')
      end

      it 'does not invent a blank line between adjacent blocks' do
        expect(clean('<div>First</div><div>Second</div>')).to eq('<div>First</div><div>Second</div>')
      end

      it 'keeps the blank line after an unwrapped first paragraph' do
        expected = '<div><div>Para 1</div><br><div>Para 2</div><br><div>Para 3</div></div>'
        [
          '<div>Para 1<div><br></div><div>Para 2</div><div><br></div><div>Para 3</div></div>',
          '<div>Para 1<div><br>Para 2</div><div><br></div><div>Para 3</div></div>',
          '<div>Para 1<br><div><br>Para 2</div><br><div>Para 3</div></div>'
        ].each do |html|
          expect(clean(html)).to eq(expected)
        end
      end

      it 'preserves a single authored line break within a paragraph' do
        expect(clean('<div>First line<br>Second line</div>')).to eq('<div>First line<br>Second line</div>')
      end
    end

    it 'does not promote trailing list-item breaks into gaps between bullets' do
      html = '<ul><li>does<br></li><li><a href="http://google.com">it</a><br></li><li>work</li></ul>'

      expect(clean(html)).to eq(
        '<ul><li>does</li><li><a href="http://google.com" target="_blank">it</a></li><li>work</li></ul>'
      )
    end

    it 'strips invalid br separators already between list items' do
      html = '<ul><li>does</li><br><li>it</li><br><li>work</li></ul>'

      expect(clean(html)).to eq('<ul><li>does</li><li>it</li><li>work</li></ul>')
    end

    it 'preserves authored line breaks inside a list item' do
      expect(clean('<ul><li>line one<br>line two</li></ul>')).to eq('<ul><li>line one<br>line two</li></ul>')
    end

    it 'removes leading and trailing empty blocks' do
      html = '<p><br></p><div>Content</div><p>&nbsp;</p>'

      expect(clean(html)).to eq('<div>Content</div>')
    end

    it 'preserves whitespace between inline elements' do
      html = "<div><strong>First</strong>\n<span>Second</span></div>"

      expect(clean(html)).to eq('<div><strong>First</strong> <span>Second</span></div>')
    end

    it 'does not turn pretty-printing around inline elements into breaks' do
      html = "<div>\n  First\n  <strong>Second</strong>\n  <span>Third</span>\n</div>"

      expect(clean(html)).to eq('<div>First <strong>Second</strong> <span>Third</span></div>')
    end

    it 'removes a Gmail signature before sanitization strips its marker' do
      html = '<div>Content</div><br id="lineBreakAtBeginningOfSignature"><div>Signature</div>'

      expect(clean(html)).to eq('<div>Content</div>')
    end

    it 'removes a signature preceded by an empty block' do
      html = '<div>Content</div><div><br></div><div>--</div><div>Signature</div>'

      expect(clean(html)).to eq('<div>Content</div>')
    end
  end
end
