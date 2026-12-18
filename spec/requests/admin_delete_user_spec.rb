# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin user deletion", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:admin) { create(:user, admin: true) }
  let!(:credential) { register_passkey(admin) }
  let(:target) { create(:user, password: "correct-horse-battery", first_name: "Sam") }
  let!(:entries) do
    [
      create(:entry, user: target, date: 1.day.ago),
      create(:entry, user: target, date: 2.days.ago)
    ]
  end

  def verify_admin_session
    get options_passkeys_verification_path, as: :json
    options = JSON.parse(response.body)
    post passkeys_verification_path,
         params: passkey_assertion(challenge: options["challenge"], user_handle: admin.id.to_s),
         as: :json
    expect(response).to have_http_status(:ok)
  end

  def fetch_delete_challenge(user = target)
    get delete_options_admin_user_path(user), as: :json
    expect(response).to have_http_status(:ok)
    JSON.parse(response.body)
  end

  before do
    sign_in admin
    verify_admin_session
    clear_enqueued_jobs
  end

  describe "GET /admin/users/:id/edit" do
    it "shows the delete button, entry count, and confirmation dialog for a regular user" do
      get edit_admin_user_path(target)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Danger zone")
      expect(response.body).to include("admin-delete-user-open")
      expect(response.body).to include("admin-delete-user-dialog")
      expect(response.body).to include("2 journal entries")
    end

    it "hides the delete button for an admin user" do
      other_admin = create(:user, admin: true)
      get edit_admin_user_path(other_admin)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Rails console")
      expect(response.body).not_to include("admin-delete-user-open")
    end

    it "shows the scheduled deletion time instead of the delete button when already pending" do
      freeze_time do
        target.update_column(:deleted_at, Time.current)
        get edit_admin_user_path(target)

        expected = (Time.current + DeleteUserJob::DELAY).utc.strftime("%Y-%m-%d %H:%M UTC")
        expect(response.body).to include(expected)
        expect(response.body).not_to include("admin-delete-user-open")
      end
    end
  end

  describe "DELETE /admin/users/:id" do
    it "schedules deletion, signs the user out everywhere, and emails them after a fresh passkey tap" do
      freeze_time do
        old_salt = target.session_salt
        target.user_sessions.create!(kind: "web", last_active_at: Time.current)

        options = fetch_delete_challenge(target)
        expect(options["userVerification"]).to eq("required")
        expect(options["allowCredentials"].map { |c| c["id"] }).to include(credential.external_id)

        assertion = passkey_assertion(challenge: options["challenge"], user_handle: admin.id.to_s)
        delete admin_user_path(target), params: { credential: assertion }, as: :json

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq(
          "status" => "ok",
          "redirect_url" => edit_admin_user_path(target)
        )

        target.reload
        expect(target.deleted_at).to be_within(1.second).of(Time.current)
        expect(target.session_salt).not_to eq(old_salt)
        expect(target.user_sessions).to be_empty

        expect(DeleteUserJob).to have_been_enqueued
          .with(target.id, target.deleted_at.to_i)
          .at(Time.current + DeleteUserJob::DELAY)

        mail_job = enqueued_jobs.find do |job|
          job["job_class"] == "ActionMailer::MailDeliveryJob" &&
            job["arguments"][0..1] == %w[UserMailer account_deletion_scheduled]
        end
        expect(mail_job).to be_present
      end
    end

    it "requires a fresh delete challenge even when the 12-hour admin passkey is fresh" do
      delete admin_user_path(target), params: {}, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(target.reload.deleted_at).to be_nil
      expect(enqueued_jobs).to be_empty
    end

    it "rejects replaying a used challenge" do
      options = fetch_delete_challenge(target)
      assertion = passkey_assertion(challenge: options["challenge"], user_handle: admin.id.to_s)
      delete admin_user_path(target), params: { credential: assertion }, as: :json
      expect(response).to have_http_status(:ok)

      other = create(:user)
      delete admin_user_path(other), params: { credential: assertion }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(other.reload.deleted_at).to be_nil
    end

    it "rejects a challenge issued for a different user" do
      other = create(:user)
      options = fetch_delete_challenge(other)
      assertion = passkey_assertion(challenge: options["challenge"], user_handle: admin.id.to_s)

      delete admin_user_path(target), params: { credential: assertion }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(target.reload.deleted_at).to be_nil
      expect(other.reload.deleted_at).to be_nil
    end

    it "rejects an expired challenge" do
      options = fetch_delete_challenge(target)
      assertion = passkey_assertion(challenge: options["challenge"], user_handle: admin.id.to_s)

      travel 6.minutes do
        delete admin_user_path(target), params: { credential: assertion }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(target.reload.deleted_at).to be_nil
      end
    end

    it "returns 422 for malformed credential payloads instead of raising 500" do
      ["x", { id: "x" }, { id: "x", response: {} }].each do |bad_credential|
        fetch_delete_challenge(target)
        delete admin_user_path(target), params: { credential: bad_credential }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(target.reload.deleted_at).to be_nil
      end
    end

    it "rejects a passkey assertion without user verification" do
      options = fetch_delete_challenge(target)
      assertion = passkey_assertion(challenge: options["challenge"], user_handle: admin.id.to_s, user_verified: false)

      delete admin_user_path(target), params: { credential: assertion }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(target.reload.deleted_at).to be_nil
    end

    it "rejects another user's passkey" do
      other_client = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
      other_admin = create(:user, admin: true)
      register_passkey(other_admin, client: other_client)

      options = fetch_delete_challenge(target)
      assertion = passkey_assertion(
        challenge: options["challenge"],
        user_handle: other_admin.id.to_s,
        client: other_client
      )

      delete admin_user_path(target), params: { credential: assertion }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(target.reload.deleted_at).to be_nil
    end

    it "refuses to delete an admin user" do
      other_admin = create(:user, admin: true)

      get delete_options_admin_user_path(other_admin), as: :json
      expect(response).to have_http_status(:forbidden)

      delete admin_user_path(other_admin), params: {}, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(other_admin.reload.deleted_at).to be_nil
    end

    it "refuses to schedule deletion twice when already pending" do
      target.update_column(:deleted_at, 5.minutes.ago)

      get delete_options_admin_user_path(target), as: :json
      expect(response).to have_http_status(:unprocessable_content)

      delete admin_user_path(target), params: {}, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(enqueued_jobs).to be_empty
    end

    it "lets the user cancel deletion by signing back in within the grace period" do
      options = fetch_delete_challenge(target)
      assertion = passkey_assertion(challenge: options["challenge"], user_handle: admin.id.to_s)
      delete admin_user_path(target), params: { credential: assertion }, as: :json
      expect(target.reload.deletion_pending?).to be(true)

      scheduled_at = target.deleted_at.to_i
      sign_out admin

      post user_session_path, params: { user: { email: target.email, password: "correct-horse-battery" } }
      expect(target.reload.deletion_pending?).to be(false)

      DeleteUserJob.perform_now(target.id, scheduled_at)
      expect(User.exists?(target.id)).to be(true)
      expect(target.entries.count).to eq(2)
    end
  end

  describe "UserMailer.account_deletion_scheduled" do
    it "includes the entry count, 1-hour grace period, and sign-in link in HTML and text" do
      mail = UserMailer.account_deletion_scheduled(target)

      expect(mail.to).to eq([target.email])
      expect(mail.subject).to eq("Your Dabble Me account is scheduled for deletion")
      sign_in_url = new_user_session_url(host: ActionMailer::Base.default_url_options[:host])
      expect(mail.html_part.body.decoded).to include("2 journal entries", "1 hour", sign_in_url)
      expect(mail.text_part.body.decoded).to include("2 journal entries", "1 hour", sign_in_url)
    end

    it "handles a user with no entries cleanly" do
      empty_user = create(:user)
      mail = UserMailer.account_deletion_scheduled(empty_user)

      expect(mail.text_part.body.decoded).to include("all associated data")
      expect(mail.text_part.body.decoded).not_to include("0 journal entries")
    end
  end
end
