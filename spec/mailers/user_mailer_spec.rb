require "rails_helper"

RSpec.describe UserMailer do
  let(:user) { create(:user, email: "mcp-test@example.com", first_name: "Ada") }

  describe "#export_ready" do
    let(:export) do
      user.exports.create!.tap do |export|
        export.update_columns(status: "ready", storage_key: "exports/x.zip", entry_count: 3, image_count: 0,
                              expires_at: 7.days.from_now)
      end
    end

    it "says to download it before deleting the account" do
      body = described_class.export_ready(export).text_part.body.decoded

      expect(body).to include("If you delete your account, the export is deleted with it")
    end

    it "says the export goes with an account that's being deleted" do
      user.update_column(:deleted_at, Time.current)
      email = described_class.export_ready(export)

      expect(email.text_part.body.decoded).to include("Your account is being deleted, and this export goes with it.")
      expect(email.html_part.body.decoded).to include("Your account is being deleted, and this export goes with it.")
    end
  end

  describe "#posting_address_changed" do
    it "comes from the new posting address and shows it" do
      email = described_class.posting_address_changed(user)
      address = "#{user.user_key}@#{ENV['SMTP_DOMAIN']}"

      expect(email.from).to eq([address])
      expect(email.to).to eq([user.email])
      expect(email.subject).to eq("Your new Dabble Me posting address")
      expect(email.body.encoded).to include(address)
    end

    it "says a password reset changed the address" do
      email = described_class.posting_address_changed(user, reason: :reset)
      expect(email.text_part.body.decoded).to include("You reset your password")
      expect(email.text_part.body.decoded).to include("#{user.user_key}@#{ENV['SMTP_DOMAIN']}")
    end
  end

  describe "#downgraded" do
    it "has a plain subject for an ended subscription" do
      expect(described_class.downgraded(user).subject).to eq("Your Dabble Me PRO has ended")
    end

    it "says what Free keeps and loses, and links to the plans" do
      email = described_class.downgraded(user)
      [email.html_part, email.text_part].each do |part|
        expect(part.body.decoded.squish).to include("Your Dabble Me PRO subscription has ended, so your account at #{user.email}",
                                                    "Journal emails drop to every other Sunday", "/subscribe")
      end
    end

    it "says nothing about the email schedule to someone who turned the emails off" do
      user.update_columns(frequency: [])
      email = described_class.downgraded(user)
      [email.html_part, email.text_part].each do |part|
        expect(part.body.decoded).not_to match(/every other Sunday|email schedule/)
      end
    end

    it "says the gift ended for a gift" do
      expect(described_class.downgraded(user, gift: true).subject).to eq("Your gift of Dabble Me PRO has ended")
    end
  end

  describe "the emails signed by Paul" do
    it "gives the support address as plain text in the text part" do
      user.update_columns(pro_trial_ends_at: 3.days.from_now)

      %i[thanks_for_paying pro_trial_ending downgraded].each do |name|
        text = described_class.public_send(name, user).text_part.body.decoded

        expect(text).to include("For support, email hello@#{ENV['MAIN_DOMAIN']}\n")
        expect(text).not_to include("<a ")
      end
    end
  end

  describe "#no_user_here" do
    let(:notification) { { "email" => "buyer@example.com", "purchaser_id" => "4444" } }

    it "says why the payment wasn't recorded, which account matched, and what to do" do
      email = described_class.no_user_here(notification, provider: "Gumroad", reason: "Because of a test.", user_id: user.id)
      body = email.body.decoded

      expect(email.to).to eq(["hello@#{ENV['MAIN_DOMAIN']}"])
      expect(email.subject).to eq("[REFUND REQUIRED] Payment Without a User")
      expect(body).to include("A Gumroad notification wasn't recorded.", "Why: Because of a test.")
      expect(body).to include("Matched account: mcp-test@example.com (user #{user.id}, #{user.plan})", "/admin/users?email=mcp-test%40example.com")
      expect(body).to include("refund it in Gumroad", "/admin/payments/new")
      expect(body).to include("purchaser_id: '4444'")
    end

    it "still sends the notification when called without a reason" do
      body = described_class.no_user_here(notification).body.decoded

      expect(body).to include("Why: No account matched this payment.", "refund it in the payment provider", "buyer@example.com")
      expect(body).not_to include("Matched account")
    end
  end

  describe "#welcome_email" do
    def welcome_text(user)
      email = described_class.welcome_email(user)
      [email.html_part.body.decoded, email.text_part.body.decoded]
    end

    it "asks a web sign-up to reply with their first entry" do
      user.update!(signup_platform: "web")

      welcome_text(user).each do |body|
        expect(body).to include("Just reply to this email with your answer")
        expect(body).to include("Have an iPhone or iPad?", ApplicationHelper::IOS_APP_STORE_URL, "sign in with #{user.email}")
        expect(body).not_to include("Open the Dabble Me app")
      end
    end

    it "leads an app sign-up to the app, with replying by email as the aside" do
      user.update!(signup_platform: "ios_app")

      welcome_text(user).each do |body|
        expect(body).to include("Open the Dabble Me app and write a sentence or two")
        expect(body).to include("Settings → Reminders")
        expect(body).to include("Prefer email? Reply to this one")
        expect(body).not_to include("Just reply to this email with your answer")
        expect(body).not_to include(ApplicationHelper::IOS_APP_STORE_URL)
      end
      text = described_class.welcome_email(user).text_part.body.decoded
      expect(text).to match(/^4\. Turn on a daily reminder/)
      expect(text).to match(/^6\. Want photos, search, editing, and On This Day/)
    end

    it "links to settings with a token instead of the posting address" do
      email = described_class.welcome_email(user)
      body = email.html_part.body.decoded + email.text_part.body.decoded

      expect(body).to include("settings?token=")
      expect(body).not_to include("/settings/#{user.user_key}")
    end

    it "gives a new PRO member the App Store link, in both parts" do
      user.update!(plan: "PRO Monthly PayHere")
      email = described_class.thanks_for_paying(user)

      expect(email.html_part.body.decoded).to include(%(href="#{ApplicationHelper::IOS_APP_STORE_URL}"))
      expect(email.text_part.body.decoded).to include(ApplicationHelper::IOS_APP_STORE_URL)
    end

    it "skips the iPhone app pitch for an Apple plan, which was bought in the app" do
      ["PRO Monthly Apple", "PRO Yearly Apple"].each do |plan|
        user.update!(plan: plan)
        email = described_class.thanks_for_paying(user)
        body = email.html_part.body.decoded + email.text_part.body.decoded

        expect(body).to include("Thanks for subscribing to")
        expect(body).not_to include(ApplicationHelper::IOS_APP_STORE_URL)
        expect(body).not_to include("On an iPhone or iPad?")
      end
    end
  end

  describe "#entry_not_saved" do
    it "tells the person the entry was not saved, without a journal body" do
      email = described_class.entry_not_saved(user)
      body = email.html_part.body.decoded + email.text_part.body.decoded

      expect(email.to).to eq([user.email])
      expect(email[:from].value).to eq("Dabble Me Support <hello@#{ENV['MAIN_DOMAIN']}>")
      expect(email.subject).to eq("Your Dabble Me entry was not saved")
      expect(body).to include("Hey Ada,", user.email, "old or mistyped posting address", "the entry was not saved", "at most once a day")
      expect(body).to include("/users/edit", "/entries/new")
      expect(body).not_to include(user.user_key)
    end
  end

  describe "#failed_entry" do
    it "goes to support with the user, the save error and the email's subject" do
      email = described_class.failed_entry(user, "Date has already been taken", "Re: It's Sunday, Nov 15. How was your day?")

      expect(email.to).to eq(["hello@#{ENV['MAIN_DOMAIN']}"])
      expect(email.subject).to eq("Error saving entry for user #{user.id}")
      [email.html_part, email.text_part].each do |part|
        body = CGI.unescapeHTML(part.body.decoded)
        expect(body).to include(user.email, "Date has already been taken", "Re: It's Sunday, Nov 15. How was your day?")
      end
    end

    it "says so when the email had no subject" do
      email = described_class.failed_entry(user, "Date has already been taken", nil)

      expect(email.text_part.body.decoded).to include("(no subject)")
    end
  end

  describe "#entry_failed" do
    it "tells the writer why and what to do" do
      email = described_class.entry_failed(user, "Date must be in 1900 or later")

      expect(email.to).to eq([user.email])
      expect(email.subject).to eq("Your Dabble Me entry didn't save")
      [email.html_part, email.text_part].each do |part|
        expect(part.body.decoded).to include("The reason: Date must be in 1900 or later. We read the date", "/settings/posting-address", "/entries/new", "Please don't reply")
      end
    end

    it "mentions the subject line only for a refused date" do
      text = described_class.entry_failed(user, "Image is too big.").text_part.body.decoded

      expect(text).to include("The reason: Image is too big.\n")
      expect(text).not_to include("subject line")
    end

    it "reads well without a reason" do
      text = described_class.entry_failed(user, nil).text_part.body.decoded

      expect(text).to include("The entry you just emailed didn't save to your journal.")
      expect(text).not_to include("The reason:")
    end
  end

  describe "#passkey_added" do
    it "sends a security notice with the passkey nickname" do
      email = described_class.passkey_added(user, "Work laptop")

      expect(email.to).to eq([user.email])
      expect(email[:from].value).to eq("Dabble Me Support <hello@#{ENV['MAIN_DOMAIN']}>")
      expect(email.subject).to include("Passkey added")
      expect(email.body.encoded).to include("Work laptop")
    end

    it "signs off with the support address and a link to the site" do
      email = described_class.passkey_added(user, "Work laptop")
      support = "hello@#{ENV['MAIN_DOMAIN']}"

      expect(email.html_part.body.decoded).to include(%(href="mailto:#{support}"), 'href="http://localhost/"')
      expect(email.text_part.body.decoded).to include("Dabble Me\n#{support}\nhttp://localhost/")
      expect(email.body.encoded).not_to include("Thanks,")
    end
  end

  describe "#oauth_app_connected" do
    it "names the app and links to Connected apps" do
      email = described_class.oauth_app_connected(user, "Claude", redirect_host: "claude.ai", verified: true)
      body = email.html_part.body.decoded + email.text_part.body.decoded

      expect(email.to).to eq([user.email])
      expect(email.subject).to eq("New app connected to your Dabble Me account")
      expect(body).to include("Claude", "claude.ai", "/security#connected-apps")
      expect(body).not_to include("unverified")
    end

    it "flags unverified apps" do
      email = described_class.oauth_app_connected(user, "Claude", redirect_host: "attacker.example")

      expect(email.text_part.body.decoded).to include("attacker.example (unverified app)")
    end
  end

  describe "the advice when it wasn't you" do
    let(:export) do
      user.exports.create!.tap do |export|
        export.update_columns(status: "ready", storage_key: "exports/x.zip", entry_count: 3, image_count: 0,
                              expires_at: 7.days.from_now)
      end
    end
    let(:emails) do
      {
        "Remove the passkey" => described_class.passkey_added(user, "Work laptop"),
        "Remove the app" => described_class.oauth_app_connected(user, "Claude"),
        "Remove any app you don't recognize" => described_class.oauth_refresh_token_reused(user, "Claude"),
        nil => described_class.posting_address_changed(user),
        "export" => described_class.export_ready(export)
      }
    end

    def bodies(email)
      [email.html_part, email.text_part].map { |part| CGI.unescapeHTML(part.body.decoded) }
    end

    it "sends an account with a password to Account Security to change it" do
      emails.each do |first_step, email|
        bodies(email).each do |body|
          expect(body).to include("/security").and match(/change your password,? and sign out of all other devices\./i)
          expect(body).to include("#{first_step}, change") if first_step.to_s.start_with?("Remove")
          expect(body).not_to include("/users/edit")
          expect(body).not_to include("your inbox")
        end
      end
    end

    it "tells an account with no password to protect its inbox instead" do
      user.update_columns(encrypted_password: "")

      emails.each_value do |email|
        bodies(email).each do |body|
          expect(body).to match(/sign out of all other devices\. You sign in with codes we email you/i)
          expect(body).to include("make sure nobody else can get into your inbox")
          expect(body).not_to include("change your password")
        end
      end
    end
  end
end
