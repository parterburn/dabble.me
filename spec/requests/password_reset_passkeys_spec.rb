require "rails_helper"

# Forgot password, and which of the account's passkeys and sign-ins it ends (User#reset_password).
RSpec.describe "Password reset and passkeys", type: :request do
  let(:new_password) { "a-brand-new-password-1" }
  let(:user) { create(:user) }

  def add_passkey(user)
    user.webauthn_credentials.create!(external_id: SecureRandom.hex(16), public_key: SecureRandom.hex(32),
                                      nickname: "Laptop", sign_count: 0)
  end

  def reset_password(user, password: new_password)
    put user_password_path, params: { user: {
      reset_password_token: user.send_reset_password_instructions,
      password: password, password_confirmation: password
    } }
    user.reload
  end

  before { add_passkey(user) }

  context "with an account from before addresses were checked" do
    before { user.update_column(:created_at, EmailSignIn::UNCLAIMED_FROM - 1.day) }

    it "removes the passkeys, says so, and leaves the posting address alone" do
      expect { reset_password(user) }.not_to(change { user.reload.user_key })

      expect(user.webauthn_credentials).to be_empty
      expect(user.valid_password?(new_password)).to be(true)
      expect(flash[:notice]).to include("removed the passkeys")
    end

    it "removes them when its address is proven, too" do
      user.update_column(:email_verified_at, Time.current)
      reset_password(user)
      expect(user.webauthn_credentials).to be_empty
    end

    it "removes the ones added since, on a later reset" do
      reset_password(user)
      add_passkey(user)
      reset_password(user, password: "another-new-password-2")
      expect(user.webauthn_credentials).to be_empty
    end

    it "removes nothing when the new password is refused" do
      reset_password(user, password: "x")
      expect(user.webauthn_credentials.count).to eq(1)
      expect(user.valid_password?("x")).to be(false)
    end

    it "keeps them on an account with 2FA on" do
      user.generate_otp_secret
      user.update!(otp_enabled: true, otp_enabled_on: Time.current)
      reset_password(user)
      expect(user.webauthn_credentials.count).to eq(1)
      expect(user.otp_enabled?).to be(true)
    end

    it "keeps an admin's" do
      user.update_column(:admin, true)
      reset_password(user)
      expect(user.valid_password?(new_password)).to be(true)
      expect(user.webauthn_credentials.count).to eq(1)
    end

    it "says nothing about passkeys when there were none" do
      user.webauthn_credentials.destroy_all
      reset_password(user)
      expect(flash[:notice]).to eq(I18n.t("devise.passwords.updated_not_active"))
    end
  end

  context "with an unclaimed account" do
    before { user.update_columns(created_at: EmailSignIn::UNCLAIMED_FROM + 1.day, email_verified_at: nil) }

    it "clears what a first code sign-in would, keeps the new password, and marks the address proven" do
      token = MobileApp.issue_token!(user)
      old_key = user.user_key
      reset_password(user)

      expect(user.webauthn_credentials).to be_empty
      expect(token.reload).to be_revoked
      expect(user.user_key).not_to eq(old_key)
      expect(user.valid_password?(new_password)).to be(true)
      expect(EmailSignIn.unclaimed?(user)).to be(false)
      expect(flash[:notice]).to include("removed the passkeys")
    end

    it "emails the new posting address, because the old one no longer saves mail" do
      expect { reset_password(user) }.to have_enqueued_mail(UserMailer, :posting_address_changed)
    end

    it "keeps a passkey added after that through the next reset" do
      reset_password(user)
      add_passkey(user)
      reset_password(user, password: "another-new-password-2")
      expect(user.webauthn_credentials.count).to eq(1)
    end
  end

  it "keeps the passkeys of a newer account whose address is proven" do
    user.update_columns(created_at: EmailSignIn::UNCLAIMED_FROM + 1.day, email_verified_at: Time.current)
    reset_password(user)
    expect(user.webauthn_credentials.count).to eq(1)
    expect(user.valid_password?(new_password)).to be(true)
  end
end
