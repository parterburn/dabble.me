require 'rails_helper'

RSpec.describe RegistrationsController, type: :controller do
  include_context 'has all objects'

  # Initiate objects
  before :each do
    request.env['devise.mapping'] = Devise.mappings[:user]
    user
  end

  describe 'posting address reset' do
    it 'requires login to see the confirmation page' do
      get :posting_address
      expect(response).to redirect_to(new_user_session_url)
    end

    it 'requires login to reset' do
      expect { post :reset_posting_address, params: { confirm_reset: '1' } }.not_to change { user.reload.user_key }
      expect(response).to redirect_to(new_user_session_url)
    end

    it 'shows the current address and what a reset does' do
      sign_in user
      get :posting_address

      expect(response.status).to eq 200
      expect(response.body).to include("#{user.user_key}@#{ENV['SMTP_DOMAIN']}")
      expect(response.body).to include('confirm_reset')
    end

    it 'does nothing until the user ticks the confirmation box' do
      sign_in user

      expect { post :reset_posting_address }.not_to change { user.reload.user_key }
      expect(response).to redirect_to(posting_address_url)
    end

    it 'resets after confirmation, keeps the photo folder, and emails the new address' do
      sign_in user
      old_key = user.user_key
      image_key = user.image_key
      ActionMailer::Base.deliveries.clear

      post :reset_posting_address, params: { confirm_reset: '1' }
      user.reload

      expect(user.user_key).not_to eq(old_key)
      expect(user.image_key).to eq(image_key)
      expect(response).to redirect_to(edit_user_registration_url)
      email = ActionMailer::Base.deliveries.last
      expect(email.subject).to eq('Your new Dabble Me posting address')
      expect(email.from).to eq(["#{user.user_key}@#{ENV['SMTP_DOMAIN']}"])
    end
  end

  describe 'email settings links' do
    it 'opens the no-login settings page from the link in the welcome email' do
      mail = UserMailer.welcome_email(user)
      html_link = Nokogiri::HTML(mail.html_part.body.to_s).css('a').find { |a| a.text == 'unsubscribe' }['href']
      text_link = mail.text_part.body.to_s[/^Unsubscribe: (\S+)/, 1]

      expect(html_link).to eq(text_link)
      get :settings, params: Rack::Utils.parse_query(URI(html_link).query)

      expect(response.status).to eq 200
      expect(response.body).to include('Unsubscribe from all emails')
    end

    it 'says so when a link no longer leads to an account' do
      get :settings, params: { token: 'not-a-real-token' }

      expect(response).to redirect_to(new_user_session_path)
      expect(flash[:alert]).to eq('That settings link no longer works. Log in to change your email settings.')
    end

    it 'opens the no-login settings page from a token link' do
      get :settings, params: { token: user.email_settings_token }

      expect(response.status).to eq 200
      expect(response.body).to include("unsubscribe?token=")
      expect(response.body).not_to include(user.user_key)
    end

    it 'sends an old link with the posting address in the path to log in' do
      get :settings, params: { user_key: user.user_key }

      expect(response).to redirect_to(new_user_session_path)
      expect(flash[:alert]).to include('no longer works')
    end

    it 'changes nothing for someone who has only the posting address' do
      expect do
        put :unsubscribe, params: { user_key: user.user_key, unsub_all: 'yes' }
      end.not_to(change { user.reload.frequency })

      expect(response).to redirect_to(new_user_session_path)
    end

    it 'retires token links when the posting address is reset' do
      token = user.email_settings_token
      user.rotate_user_key!

      get :settings, params: { token: token }
      expect(response).to redirect_to(new_user_session_path)
    end

    it 'sends someone with no link at all to their own settings' do
      get :settings

      expect(response).to redirect_to(edit_user_registration_url)
    end

    it 'unsubscribes through a token link' do
      params = {
        token: user.email_settings_token,
        unsub_all: 'yes',
        user: { 'send_time(5i)': '16:00:00', send_timezone: 'Pacific Time (US & Canada)', send_past_entry: '1' }
      }
      post :unsubscribe, params: params, as: :json

      expect(response).to redirect_to(settings_url(token: user.email_settings_token))
      expect(user.reload.frequency).to be_empty
    end

    it 'sends a dead link to log in instead of erroring' do
      post :unsubscribe, params: { token: 'not-a-token', unsub_all: 'yes', user: { 'send_time(5i)': '16:00:00' } }, as: :json

      expect(response).to redirect_to(new_user_session_url)
    end

    it 'never shows the full email address, even without a name' do
      user.update_columns(first_name: nil, last_name: nil)

      get :settings, params: { token: user.email_settings_token }

      expect(response.body).not_to include(user.email)
      expect(response.body).to include(user.masked_email)
    end
  end

  describe 'edit' do
    it 'should redirect to root url if not logged in' do
      get :edit
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    it 'should show edit screen if signed in' do
      sign_in user
      get :edit
      expect(response.status).to eq 200
      expect(response.body).to have_content("#{user.user_key}@#{ENV['SMTP_DOMAIN']}")
    end

    it "puts the plan and then the posting address first, over what can be saved" do
      sign_in paid_user
      get :edit
      page = Capybara.string(response.body)

      expect(page.all(".tw h2").map(&:text)).to eq ["Your posting address", "Email schedule", "Entry templates",
                                                    "Dates for your tags", "Profile", "Updates"]
      expect(page.all(".tw section").first(2).pluck(:id)).to eq %w[plan posting-address]
      expect(page.find("#posting-address")).to have_content("#{paid_user.user_key}@#{ENV.fetch('SMTP_DOMAIN')}").and have_button("Copy")
      expect(page.find("#posting-address p")).to have_link("Get a new address", href: posting_address_path)
    end

    it 'leaves the past-entry choices out for a journal they would not apply to yet' do
      sign_in paid_user
      get :edit
      page = Nokogiri::HTML(response.body)
      # A new journal: nothing to leave out yet, and nothing over a year old, so no card for them.
      expect(page.at_css("#past-entry-filters")).to be_nil
      expect(page.at_css("#email-schedule #user_send_past_entry")).to be_present
      expect(page.at_css('#user_past_filter')).to be_nil
      expect(page.at_css('input[type=checkbox]#user_way_back_past_entries')).to be_nil
    end

    it 'offers them to a longer journal, with "only the past year" ticked while older entries are off' do
      6.times { |n| FactoryBot.create(:entry, user: paid_user, body: 'text', date: 2.years.ago + n.days) }
      paid_user.update!(way_back_past_entries: false)
      sign_in paid_user
      get :edit
      page = Nokogiri::HTML(response.body)
      expect(page.at_css('#user_past_filter')).to be_present
      # The box is the setting turned round: ticked sends 0, unticked 1.
      box = page.at_css('input[type=checkbox]#user_way_back_past_entries')
      expect(box['checked']).to eq('checked')
      expect(box['value']).to eq('0')
      expect(page.at_css('input[type=hidden][name="user[way_back_past_entries]"]')['value']).to eq('1')
      expect(page.text).to include('Limit entries to the past year')
    end

    it "keeps the filters in view with the email box unticked, as Rewind and the app go by them too" do
      6.times { |n| FactoryBot.create(:entry, user: paid_user, body: "text", date: 2.years.ago + n.days) }
      paid_user.update!(send_past_entry: false)
      sign_in paid_user
      get :edit
      filters = Capybara.string(response.body).find("#past-entry-filters")
      expect(filters).to have_field("Leave out past entries that mention").and have_field("Limit entries to the past year")
      expect(filters).to have_content("in Rewind on Today, and in the iPhone app's reminders and widget")
    end

    it "shows a Free account only the words to leave out, which come with PRO" do
      6.times { |n| FactoryBot.create(:entry, user: user, body: "text", date: 2.years.ago + n.days) }
      sign_in user
      get :edit
      filters = Capybara.string(response.body).find("#past-entry-filters")
      expect(filters).to have_field("Leave out past entries that mention", readonly: true)
      expect(filters).to have_no_field("Limit entries to the past year")
    end

    it 'leaves "only the past year" unticked while older entries are on' do
      6.times { |n| FactoryBot.create(:entry, user: paid_user, body: 'text', date: 2.years.ago + n.days) }
      sign_in paid_user
      get :edit
      expect(Nokogiri::HTML(response.body).at_css('input[type=checkbox]#user_way_back_past_entries')['checked']).to be_nil
    end

    it 'renders edit when a user entry has an unclosed angle bracket followed by 400+ words and a hashtag' do
      filler = (1..410).map { |i| "word#{i}<br>" }.join(' ')
      paid_user.entries.create!(date: 3.days.ago, body: "<p>Note <sigh #{filler} #resilience</p>")
      sign_in paid_user

      get :edit

      expect(response.status).to eq 200
      expect(response.body).to include('resilience')
    end

    it 'should let user edit from an email link without signing in' do
      get :settings, params: { token: user.email_settings_token }
      expect(response.status).to eq 200
      expect(response.body).to have_css('input[type=checkbox][disabled]', count: 6)
    end

    it 'should let paid user edit all settings' do
      get :settings, params: { token: paid_user.email_settings_token }
      expect(response.status).to eq 200
      expect(response.body).to have_css('input[type=checkbox][disabled]', count: 0)
    end

    it 'should let user easily unsubscribe' do
      params = {
        token: user.email_settings_token,
        unsub_all: 'yes',
        user: {
          'send_time(5i)': '16:00:00',
          send_timezone: 'Pacific Time (US & Canada)',
          send_past_entry: '1'
        }
      }
      post :unsubscribe, params: params, as: :json
      expect(response.status).to eq 302
      expect(response).to redirect_to(settings_url(token: user.email_settings_token))
      expect(user.reload.frequency.count).to eq 0
    end

    it 'should let paid user easily update settings' do
      params = {
        token: paid_user.email_settings_token,
        frequency: { 'Mon' => '1', 'Wed'=>'1', 'Fri'=>'1'},
        user: {
          'send_time(5i)': '16:00:00',
          send_timezone: 'Pacific Time (US & Canada)',
          send_past_entry: '1'
        }
      }
      post :unsubscribe, params: params, as: :json
      expect(response.status).to eq 302
      expect(response).to redirect_to(settings_url(token: paid_user.email_settings_token))
      expect(paid_user.reload.frequency).to eq ['Mon', 'Wed', 'Fri']
      expect(paid_user.send_timezone).to eq 'Pacific Time (US & Canada)'
      expect(paid_user.send_time.hour).to eq 16
      expect(paid_user.send_past_entry).to eq true
    end

    it 'should prevent free users from changing frequency' do
      params = {
        token: user.email_settings_token,
        frequency: { 'Mon' => '1', 'Wed'=>'1', 'Fri'=>'1'},
        user: {
          'send_time(5i)': '16:00:00',
          send_timezone: 'Pacific Time (US & Canada)',
          send_past_entry: '1'
        }
      }
      post :unsubscribe, params: params, as: :json
      expect(response.status).to eq 302
      expect(response).to redirect_to(settings_url(token: user.email_settings_token))
      expect(user.reload.frequency).to eq ['Sun']
      expect(user.send_timezone).to eq 'Pacific Time (US & Canada)'
      expect(user.send_time.hour).to eq 16
      expect(user.send_past_entry).to eq true
    end

    it 'does not allow changing email or password through an email link' do
      original_email = user.email
      original_password_hash = user.encrypted_password

      put :unsubscribe, params: {
        token: user.email_settings_token,
        user: {
          email: 'attacker@example.net',
          password: 'NewPassword123!',
          password_confirmation: 'NewPassword123!',
          'send_time(5i)': '09:00:00',
          send_timezone: 'UTC'
        }
      }

      expect(response.status).to eq 302
      user.reload
      expect(user.email).to eq original_email
      expect(user.encrypted_password).to eq original_password_hash
    end

    it 'disables automatic sign-in after password reset so OTP cannot be bypassed' do
      expect(Devise.sign_in_after_reset_password).to eq false
    end
  end

  describe 'update' do
    let(:params) do
      {
        frequency: { 'Sun'=>'1', 'Mon'=>'1', 'Tue'=>'1' },
        user: {
          first_name: 'Testy',
          last_name: "O'tester",
          'send_time(5i)': '20:00:00',
          send_timezone: 'Central Time (US & Canada)',
          send_past_entry: '0',
          email: user.email,
          password: '',
          password_confirmation: '',
          current_password: ''
        }
      }
    end

    it 'should redirect to root url if not logged in' do
      post :update, params: params
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    it 'should allow user updates to basic info' do
      sign_in user
      expect(user.frequency.count).to eq 1
      post :update, params: params
      expect(response.status).to eq 302
      expect(response).to redirect_to(edit_user_registration_url)
      expect(user.reload.frequency.count).to eq 1
      expect(user.full_name).to eq "Testy O'tester"
      expect(user.send_timezone).to eq 'Central Time (US & Canada)'
      expect(user.send_time.hour).to eq 20
      expect(user.send_past_entry).to eq false
    end

    it 'should not allow user updates to non-basic info with incorrect password' do
      sign_in user
      old_email = user.email
      old_full_name = user.full_name
      expect(user.frequency.count).to eq 1
      post :update, params: params.deep_merge(user: { email: Faker::Internet.email, current_password: 'wrong' })
      expect(response.status).to eq 302
      expect(response).to redirect_to(edit_user_registration_url)
      expect(user.reload.frequency).to eq ['Sun']
      expect(user.email).to eq old_email
      expect(user.full_name).to eq old_full_name
    end

    it 'should allow user updates to security settings with correct password' do
      sign_in paid_user
      expect(paid_user.frequency.count).to eq 1
      old_password = paid_user.encrypted_password
      email = Faker::Internet.email
      old_email = paid_user.email
      post :update, params: {user: { email: email, password: 'blueblue', password_confirmation: 'blueblue', current_password: paid_user.password }}, as: :json
      expect(response.status).to eq 302
      # The new email waits for a code sent to it (EmailChangesController); the password saves now.
      expect(response).to redirect_to(email_change_url)
      expect(paid_user.reload.email).to eq old_email
      expect(paid_user.pending_email).to eq email.downcase
      expect(paid_user.encrypted_password).not_to eq old_password
    end

    it 'should not allow user updates to frequency for free users' do
      sign_in user
      expect(user.frequency.count).to eq 1
      post :update, params: params, as: :json
      expect(response.status).to eq 302
      expect(response).to redirect_to(edit_user_registration_url)
      expect(user.reload.frequency).to eq ['Sun']
      expect(user.full_name).to eq "Testy O'tester"
    end

    it 'redirects legacy delete-account submit to the dedicated page' do
      sign_in user
      post :update, params: {
        submit_method: "delete account",
        user: { current_password: user.password }
      }
      expect(response).to redirect_to(delete_account_url)
      expect(flash[:alert]).to include("moved")
    end
  end

  describe "delete_account" do
    it "redirects when not signed in" do
      get :delete_account
      expect(response).to redirect_to(new_user_session_url)
    end

    it "renders when signed in" do
      sign_in user
      get :delete_account
      expect(response).to have_http_status(:ok)
      expect(response.body).to match(/delete your account/i)
    end

    it "says a subscription billed at Gumroad or PayPal will need cancelling there" do
      { "PRO Monthly Gumroad" => "Gumroad", "PRO Yearly PayPal" => "PayPal" }.each do |plan, service|
        sign_in FactoryBot.create(:user, plan: plan)
        get :delete_account
        text = Nokogiri::HTML(response.body).at_css("[role=alert]").text.squish

        expect(text).to eq("You will need to cancel your paid subscription separately at #{service} if billing is active there.")
      end
    end

    it "says a Stripe plan with no customer on file may need cancelling, and nothing when there is one" do
      sign_in FactoryBot.create(:user, plan: "PRO Monthly PayHere", stripe_id: nil)
      get :delete_account
      expect(Nokogiri::HTML(response.body).at_css("[role=alert]").text.squish).to start_with("You may need to cancel your paid subscription separately at Stripe")

      linked = FactoryBot.create(:user, plan: "PRO Monthly PayHere")
      linked.update_column(:stripe_id, "cus_123")
      sign_in linked
      get :delete_account
      expect(response.body).not_to include("cancel your paid subscription")
    end

    it "says nothing about cancelling when the plan has no billing service" do
      sign_in FactoryBot.create(:user, plan: "PRO Forever")
      get :delete_account

      expect(response.body).not_to include("cancel your paid subscription")
    end
    it "shows the email code fallback and omits passkey button when the user has no passkeys" do
      sign_in user
      get :delete_account
      expect(response.body).to include("Email me a code")
      expect(response.body).not_to include("delete-with-passkey")
    end

    it "shows the passkey button when the user has a passkey" do
      register_passkey(user)
      sign_in user
      get :delete_account
      expect(response.body).to include("delete-with-passkey")
    end
  end

  describe "destroy" do
    around do |example|
      ActiveJob::Base.queue_adapter = :test
      example.run
    ensure
      # Always restore the test-env default. Capturing queue_adapter while a
      # TestAdapter is active (e.g. from ActiveJob::TestHelper) and writing it
      # back leaks enqueue-only delivery into later examples.
      ActiveJob::Base.queue_adapter = :inline
    end

    it "redirects when not signed in" do
      delete :destroy, params: { user: { current_password: "anything" } }
      expect(response).to redirect_to(new_user_session_url)
    end

    it "rejects wrong password" do
      sign_in user
      expect do
        delete :destroy, params: { user: { current_password: "wrong-password" } }
      end.not_to(change { user.reload.deleted_at })
      expect(response).to redirect_to(delete_account_url)
      expect(flash[:alert]).to eq("Incorrect current password.")
    end

    it "schedules deletion with correct password" do
      sign_in user
      expect do
        delete :destroy, params: { user: { current_password: user.password } }
      end.to have_enqueued_job(DeleteUserJob).with(user.id, kind_of(Integer))
      expect(user.reload.deleted_at).to be_present
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to include('Sign back in before then to cancel deletion')
    end

    it "schedules deletion for a password account with a valid emailed code" do
      sign_in user
      code = EmailCode.issue!(user.email, purpose: "confirm", user: user)

      expect do
        delete :destroy, params: { user: { current_password: "", email_code: code } }
      end.to have_enqueued_job(DeleteUserJob).with(user.id, kind_of(Integer))
      expect(user.reload.deleted_at).to be_present
      expect(response).to redirect_to(root_path)
    end

    it "rejects a wrong or reused emailed code and keeps the code panel open" do
      sign_in user
      expect do
        delete :destroy, params: { user: { current_password: "", email_code: "000000" } }
      end.not_to(change { user.reload.deleted_at })
      expect(response).to redirect_to(delete_account_url)
      expect(flash[:alert]).to eq("That code didn't work. Send a new one and try again.")
      expect(flash[:show_email_code]).to be(true)
    end

    it "schedules deletion with a valid password even when email_code has wrong text" do
      sign_in user
      expect do
        delete :destroy, params: { user: { current_password: user.password, email_code: "000000" } }
      end.to have_enqueued_job(DeleteUserJob).with(user.id, kind_of(Integer))
      expect(user.reload.deleted_at).to be_present
      expect(response).to redirect_to(root_path)
    end

    def store_delete_challenge(challenge, purpose: "delete_account", issued_at: Time.current.to_i)
      session[Passkeys::VerificationsController::CHALLENGE_KEY] = {
        "challenge" => challenge,
        "user_id" => user.id,
        "purpose" => purpose,
        "issued_at" => issued_at
      }
    end

    it "schedules deletion with a valid passkey assertion without granting AdminAccess" do
      credential = register_passkey(user)
      challenge = WebAuthn::Credential.options_for_get(
        allow: [credential.external_id],
        user_verification: "required"
      ).challenge
      assertion = passkey_assertion(challenge: challenge, user_handle: user.id.to_s)

      sign_in user
      store_delete_challenge(challenge)

      expect do
        delete :destroy, params: { passkey_assertion: assertion.to_json }
      end.to have_enqueued_job(DeleteUserJob).with(user.id, kind_of(Integer))
      expect(user.reload.deleted_at).to be_present
      expect(session[AdminAccess::SESSION_KEY]).to be_nil
      expect(response).to redirect_to(root_path)
    end

    it "rejects a passkey challenge issued for admin verification or expired" do
      credential = register_passkey(user)
      challenge = WebAuthn::Credential.options_for_get(
        allow: [credential.external_id],
        user_verification: "required"
      ).challenge
      assertion = passkey_assertion(challenge: challenge, user_handle: user.id.to_s)
      sign_in user

      store_delete_challenge(challenge, purpose: "admin_verify")
      expect do
        delete :destroy, params: { passkey_assertion: assertion.to_json }
      end.not_to(change { user.reload.deleted_at })
      expect(flash[:alert]).to eq("That passkey couldn't be confirmed. Try again.")

      store_delete_challenge(challenge, issued_at: 6.minutes.ago.to_i)
      expect do
        delete :destroy, params: { passkey_assertion: assertion.to_json }
      end.not_to(change { user.reload.deleted_at })
      expect(flash[:alert]).to eq("That passkey couldn't be confirmed. Try again.")
    end

    it "rejects an invalid, malformed, or unchallenged passkey assertion" do
      register_passkey(user)
      sign_in user

      expect do
        delete :destroy, params: { passkey_assertion: "not-json" }
      end.not_to(change { user.reload.deleted_at })
      expect(flash[:alert]).to eq("That passkey couldn't be confirmed. Try again.")

      store_delete_challenge("live-challenge")
      expect do
        delete :destroy, params: { passkey_assertion: { id: "bad", response: {} }.to_json }
      end.not_to(change { user.reload.deleted_at })
      expect(flash[:alert]).to eq("That passkey couldn't be confirmed. Try again.")

      other = FactoryBot.create(:user)
      other_client = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
      other_cred = register_passkey(other, client: other_client)
      challenge = WebAuthn::Credential.options_for_get(
        allow: [other_cred.external_id],
        user_verification: "required"
      ).challenge
      assertion = passkey_assertion(challenge: challenge, user_handle: other.id.to_s, client: other_client)
      store_delete_challenge(challenge)

      expect do
        delete :destroy, params: { passkey_assertion: assertion.to_json }
      end.not_to(change { user.reload.deleted_at })
      expect(flash[:alert]).to eq("That passkey couldn't be confirmed. Try again.")
    end

    it "still refuses admin deletion even with a valid code" do
      admin = FactoryBot.create(:user, admin: true)
      register_passkey(admin)
      code = EmailCode.issue!(admin.email, purpose: "confirm", user: admin)

      sign_in admin
      AdminAccess.record_passkey!(session, admin)

      expect do
        delete :destroy, params: { user: { email_code: code } }
      end.not_to(change { admin.reload.deleted_at })
      expect(response).to redirect_to(security_path)
    end
  end

  describe 'creating a user' do
    it 'should see the email-first create user form, with no password' do
      get :new
      expect(response.body).to have_field('user_email')
      expect(response.body).not_to have_field('user_password')
      expect(response.status).to eq 200
    end

    it 'makes no account from the old password form' do
      expect do
        post :create, params: { user: { email: 'new@example.com', password: 'a long password', password_confirmation: 'a long password' } }
      end.not_to change(User, :count)

      expect(response).to redirect_to(new_user_registration_path)
    end

    it 'should be able to create free user and send that user an email' do
      email = Faker::Internet.email
      new_free_user = User.create!(email: email, passwordless_signup: true)

      expect(ActionMailer::Base.deliveries.last.to).to eq [email]
      expect(ActionMailer::Base.deliveries.last.subject).to eq "Let's write your first Dabble Me entry"

      new_entry_email_body = "Here's my entry."
      new_entry_email_body2 = "and I'm sticking to it."

      # Check that EmailProcessor will take email and create an entry for it
      params = { to: [{
                    full: "#{new_free_user.user_key}@#{ENV['SMTP_DOMAIN']}",
                    email: "#{new_free_user.user_key}@#{ENV['SMTP_DOMAIN']}",
                    token: "#{new_free_user.user_key}",
                    host: "#{ENV['SMTP_DOMAIN']}",
                    name: nil
                  }],
                  subject: "Let's write your first Dabble Me entry",
                  body: new_entry_email_body }

      email = FactoryBot.build(:email, params)
      expect{ EmailProcessor.new(email).process }.to change{ new_free_user.entries.count }.by(1)
      expect(new_free_user.entries.last.body).to include new_entry_email_body
      expect(new_free_user.entries.last.date.strftime('%Y-%m-%d')).to eq Time.now.in_time_zone(new_free_user.send_timezone).strftime('%Y-%m-%d')

      # Check that sending two emails on the same day merge into 1 Entry
      params2 = { to: [{
                    full: "#{new_free_user.user_key}@#{ENV['SMTP_DOMAIN']}",
                    email: "#{new_free_user.user_key}@#{ENV['SMTP_DOMAIN']}",
                    token: "#{new_free_user.user_key}",
                    host: "#{ENV['SMTP_DOMAIN']}",
                    name: nil
                  }],
                  subject: "Let's write your first Dabble Me entry",
                  body: new_entry_email_body2 }

      email2 = FactoryBot.build(:email, params2)
      expect{ EmailProcessor.new(email2).process }.to change{ new_free_user.entries.count }.by(0)
      expect(new_free_user.entries.last.body).to include new_entry_email_body
      expect(new_free_user.entries.last.body).to include new_entry_email_body2
      expect(new_free_user.entries.last.date.strftime('%Y-%m-%d')).to eq Time.now.in_time_zone(new_free_user.send_timezone).strftime('%Y-%m-%d')
    end

    it 'should be able to create paid user and send that user an email with basic formatting' do
      email = Faker::Internet.email
      new_paid_user = User.create!(email: email, passwordless_signup: true)
      new_paid_user.plan = 'PRO Monthly Gumroad'
      new_paid_user.save
      expect(ActionMailer::Base.deliveries.last.to).to eq [email]
      expect(ActionMailer::Base.deliveries.last.subject).to eq "Let's write your first Dabble Me entry"

      new_entry_email_body = Faker::Lorem.paragraph
      new_entry_email_body2 = Faker::Lorem.paragraph

      # Check that EmailProcessor will take email and create an entry for it
      params = { to: [{
                    full: "#{new_paid_user.user_key}@#{ENV['SMTP_DOMAIN']}",
                    email: "#{new_paid_user.user_key}@#{ENV['SMTP_DOMAIN']}",
                    token: "#{new_paid_user.user_key}",
                    host: "#{ENV['SMTP_DOMAIN']}",
                    name: nil
                  }],
                  subject: "Let's write your first Dabble Me entry",
                  body: new_entry_email_body }

      email = FactoryBot.build(:email, params)
      expect{ EmailProcessor.new(email).process }.to change{ new_paid_user.entries.count }.by(1)
      expect(new_paid_user.entries.last.body).to include new_entry_email_body
      expect(new_paid_user.entries.last.date.strftime('%Y-%m-%d')).to eq Time.now.in_time_zone(new_paid_user.reload.send_timezone).strftime('%Y-%m-%d')

      params = { to: [{
                    full: "#{new_paid_user.user_key}@#{ENV['SMTP_DOMAIN']}",
                    email: "#{new_paid_user.user_key}@#{ENV['SMTP_DOMAIN']}",
                    token: "#{new_paid_user.user_key}",
                    host: "#{ENV['SMTP_DOMAIN']}",
                    name: nil
                  }],
                  subject: "Let's write your first Dabble Me entry",
                  body: new_entry_email_body2 }

      email2 = FactoryBot.build(:email, params)
      expect{ EmailProcessor.new(email2).process }.to change{ new_paid_user.entries.count }.by(0)
      expect(new_paid_user.entries.last.body).to include new_entry_email_body
      expect(new_paid_user.entries.last.body).to include new_entry_email_body2
      expect(new_paid_user.entries.last.date.strftime('%Y-%m-%d')).to eq Time.now.in_time_zone(new_paid_user.send_timezone).strftime('%Y-%m-%d')
    end
  end
end
