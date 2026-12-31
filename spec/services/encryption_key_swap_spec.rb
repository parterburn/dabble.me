# frozen_string_literal: true

require "rails_helper"

RSpec.describe EncryptionKeySwap do
  old_keys = EncryptionHelpers::OLD_KEYS
  new_keys = EncryptionHelpers::NEW_KEYS

  before(:all) do
    # What config.active_record.encryption.extend_queries does when a server starts with second
    # keys. Without them it changes no query, so it can stay for the specs that follow.
    ActiveRecord::Encryption::ExtendedDeterministicQueries.install_support
    ActiveRecord::Encryption::ExtendedDeterministicUniquenessValidator.install_support
  end

  around do |example|
    config = ActiveRecord::Encryption.config
    original = [config.primary_key, config.deterministic_key, config.key_derivation_salt]
    use_encryption_keys(old_keys)
    example.run
  ensure
    use_encryption_keys(original)
  end

  let!(:user) do
    create(:user, first_name: "Ann", otp_auth_secret: "OTPSECRET", app_settings_hash: { "entry_template" => [{ "text" => "One Win" }] })
  end
  let!(:entry) do
    create(:entry, user: user, body: "<p>Zoë’s birthday 🎂 #{'and cake ' * 40}</p>", original_email_body: "raw reply",
                   original_email: { "headers" => { "Subject" => "Re: Sunday" } })
  end

  def reencrypt_everything
    jobs = [[]]
    allow(EncryptionKeySwapWorker).to receive(:perform_async) { |*arguments| jobs << arguments }
    EncryptionKeySwapWorker.new.perform(*jobs.shift) while jobs.any?
  end

  def expect_everything_readable
    expect_entry_readable
    expect_user_readable
  end

  def expect_entry_readable
    found = Entry.find(entry.id)
    expect(found.body).to eq("<p>Zoë’s birthday 🎂 #{'and cake ' * 40}</p>")
    expect(found.original_email_body).to eq("raw reply")
    expect(found.original_email).to eq("headers" => { "Subject" => "Re: Sunday" })
  end

  def expect_user_readable
    expect(User.find(user.id)).to have_attributes(first_name: "Ann", otp_auth_secret: "OTPSECRET", user_key: user.user_key,
                                                  app_settings_hash: { "entry_template" => [{ "text" => "One Win" }] })
    expect(User.find_by(user_key: user.user_key)).to eq(user)
    expect(User.where(user_key: "nobody").or(User.where(image_key: user.image_key))).to contain_exactly(user)
  end

  it "covers every encrypted model but the check, which goes last" do
    expect(described_class.models).to contain_exactly(Entry, Export, Hashtag, PushReminder, User)
  end

  it "has no deterministic column that Rails would keep writing with the old keys" do
    fixed = [*described_class.models, EncryptionCheck].flat_map do |model|
      model.deterministic_encrypted_attributes.select { |column| model.type_for_attribute(column).fixed? }
    end
    expect(fixed).to be_empty
  end

  it "replaces the keys with everything readable at each step" do
    EncryptionCheck.verify!

    # The new keys are only read, so servers that don't have them yet can still read everything.
    use_encryption_keys(old_keys, new_keys)
    expect(EncryptionCheck.verify!).to be(true)
    expect_everything_readable
    before_switch = create(:user)
    use_encryption_keys(old_keys)
    expect(User.find_by(user_key: before_switch.user_key)).to eq(before_switch)

    # Switched: what's new is written with the new keys, and a server still on the last step reads it.
    use_encryption_keys(new_keys, old_keys)
    expect(EncryptionCheck.verify!).to be(true)
    expect_everything_readable
    after_switch = create(:user)
    use_encryption_keys(old_keys, new_keys)
    expect(User.find_by(user_key: after_switch.user_key)).to eq(after_switch)

    use_encryption_keys(new_keys, old_keys)
    expect { described_class.finish! }.to raise_error(described_class::NotReady, /not readable with the first keys alone/)
    updated_at = entry.reload.updated_at
    reencrypt_everything
    expect(described_class.tally.values.flat_map(&:values)).to all(have_attributes(second: 0, unreadable: 0))
    described_class.finish!
    expect(entry.reload.updated_at).to eq(updated_at)

    # The old keys are gone.
    use_encryption_keys(new_keys)
    expect(EncryptionCheck.verify!).to be(true)
    expect_everything_readable
    expect(User.find_by(user_key: before_switch.user_key)).to eq(before_switch)

    use_encryption_keys(old_keys)
    expect { EncryptionCheck.verify! }.to raise_error(EncryptionCheck::Failed)
  end

  it "won't start a server whose old keys were removed before the end" do
    EncryptionCheck.verify!
    use_encryption_keys(new_keys, old_keys)
    reencrypt_everything

    use_encryption_keys(new_keys)
    expect { EncryptionCheck.verify! }.to raise_error(EncryptionCheck::Failed)
  end

  it "can go back to the old keys at any point before they're removed" do
    use_encryption_keys(new_keys, old_keys)
    described_class.reencrypt_batch(Entry)
    use_encryption_keys(old_keys, new_keys)
    expect_everything_readable

    reencrypt_everything
    use_encryption_keys(old_keys)
    expect_everything_readable
  end

  it "keeps posting keys unique across both sets of keys" do
    use_encryption_keys(new_keys, old_keys)
    other = build(:user, user_key: user.user_key)

    expect(other).not_to be_valid
    expect(other.errors[:user_key]).to be_present
    expect(User.find(user.id)).to be_valid
  end

  it "leaves what the writer saved while a batch was running" do
    use_encryption_keys(new_keys, old_keys)
    rows = described_class.send(:stored_rows, Entry, 0)
    allow(described_class).to receive(:stored_rows).and_return(rows)
    Entry.find(entry.id).update!(body: "Written just now")

    described_class.reencrypt_batch(Entry)

    use_encryption_keys(new_keys)
    expect(Entry.find(entry.id)).to have_attributes(body: "Written just now", original_email_body: "raw reply")
  end

  it "reports a value neither set can read, changes nothing in it, and doesn't finish" do
    unreadable = '{"p":"AAAA","h":{"iv":"AAAAAAAAAAAAAAAA","at":"AAAAAAAAAAAAAAAAAAAAAA=="}}'
    store_plaintext(entry, "body", unreadable)
    use_encryption_keys(new_keys, old_keys)
    reencrypt_everything

    expect(described_class.tally["Entry"][:body]).to have_attributes(first: 0, second: 0, unreadable: 1, unreadable_ids: [entry.id])
    expect(stored_value(entry, "body")).to eq(unreadable)
    expect { described_class.finish! }.to raise_error(described_class::NotReady, /1 values/)
  end

  it "does nothing without the second keys" do
    before = stored_value(entry, "body")

    expect { described_class.reencrypt_batch(Entry) }.to raise_error(described_class::NotReady)
    expect { described_class.finish! }.to raise_error(described_class::NotReady)
    expect(stored_value(entry, "body")).to eq(before)
  end

  it "goes through a table in batches" do
    stub_const("#{described_class}::BATCH_SIZE", 2)
    create_list(:user, 4)
    use_encryption_keys(new_keys, old_keys)
    reencrypt_everything

    expect(described_class.tally["User"][:user_key]).to have_attributes(first: User.count, second: 0)
  end

  it "gives each set of keys the same short codes on every server" do
    use_encryption_keys(new_keys, old_keys)
    codes = described_class.key_codes
    expect(codes[:first].values + codes[:second].values).to all(match(/\A\h{8}\z/)).and(satisfy { |all| all.uniq.size == 4 })

    use_encryption_keys(old_keys)
    expect(described_class.key_codes).to eq(first: codes[:second], second: { primary: nil, deterministic: nil })
  end
end
