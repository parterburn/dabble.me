# frozen_string_literal: true

# A second set of Active Record Encryption keys, which the app reads with and never writes with.
# It lets a running site move from one set of keys to another (EncryptionKeySwap; the steps are in
# AGENTS.md, "Replacing the encryption keys"). Unset, as it normally is, nothing changes.
module SecondEncryptionKeys
  PREFIX = "ACTIVE_RECORD_ENCRYPTION_SECOND_"
  NAMES = %w[PRIMARY_KEY DETERMINISTIC_KEY KEY_DERIVATION_SALT].map { |name| "#{PREFIX}#{name}" }.freeze

  class << self
    # All three, or it's treated as unset (and EncryptionCheck refuses to start the server).
    def set?
      missing.empty?
    end

    def partly_set?
      missing.any? && missing.size < NAMES.size
    end

    def missing
      NAMES.select { |name| ENV[name].blank? }
    end

    # For config.active_record.encryption.previous. One scheme for each kind of column; Rails gives
    # a column only the scheme that matches its own kind.
    def previous_schemes(digest)
      primary, deterministic, salt = NAMES.map { |name| ENV.fetch(name) }
      [
        { key_provider: key_provider(primary, salt, digest) },
        { key_provider: key_provider(deterministic, salt, digest), deterministic: true }
      ]
    end

    private

    # Derived here because Rails' own providers always use the first set's salt.
    def key_provider(password, salt, digest)
      length = ActiveRecord::Encryption::Cipher.new.key_length
      secret = ActiveSupport::KeyGenerator.new(password, hash_digest_class: digest).generate_key(salt, length)
      ActiveRecord::Encryption::KeyProvider.new(ActiveRecord::Encryption::Key.new(secret))
    end
  end
end
