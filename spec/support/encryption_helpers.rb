# Helpers for specs about encrypted columns.
module EncryptionHelpers
  # The value stored in the database, without decryption.
  def stored_value(record, column)
    record.class.connection.select_value(
      "SELECT #{column}::text FROM #{record.class.table_name} WHERE id = #{record.id}"
    )
  end

  # Writes a value straight into the column, skipping encryption.
  def store_plaintext(record, column, value)
    connection = record.class.connection
    connection.execute(
      "UPDATE #{record.class.table_name} SET #{column} = #{connection.quote(value)} WHERE id = #{record.id}"
    )
  end

  def ciphertext?(text)
    payload = JSON.parse(text.to_s)
    payload.is_a?(Hash) && payload.key?("p") && payload.key?("h")
  rescue JSON::ParserError
    false
  end

  # Two sets of made-up keys, as [primary, deterministic, salt].
  OLD_KEYS = %w[old-primary-key-0123456789abcdef old-lookup-key-0123456789abcdef old-salt-0123456789abcdef].freeze
  NEW_KEYS = %w[new-primary-key-0123456789abcdef new-lookup-key-0123456789abcdef new-salt-0123456789abcdef].freeze

  # What a server started with these keys in its environment would have. Encrypted columns build
  # their schemes from the configuration when a model's columns are read, so the models are reset.
  def use_encryption_keys(first, second = nil)
    config = ActiveRecord::Encryption.config
    config.primary_key, config.deterministic_key, config.key_derivation_salt = first
    with_env(SecondEncryptionKeys::NAMES.zip(second || []).to_h) do
      config.previous_schemes.clear
      config.previous = SecondEncryptionKeys.previous_schemes(OpenSSL::Digest::SHA256) if SecondEncryptionKeys.set?
    end
    ActiveRecord::Encryption.reset_default_context
    [*EncryptionKeySwap.models, EncryptionCheck].each(&:reset_column_information)
  end

  def with_env(values)
    previous = values.keys.index_with { |key| ENV[key] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    previous.each { |key, value| ENV[key] = value }
  end
end

RSpec.configure { |config| config.include EncryptionHelpers }
