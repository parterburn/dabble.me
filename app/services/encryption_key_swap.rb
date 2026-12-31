# frozen_string_literal: true

# Moves every encrypted value from the second set of keys (SecondEncryptionKeys) to the first, while
# the site runs. The steps around it are in AGENTS.md, "Replacing the encryption keys".
#
# It works on the stored text of a column, not on records, so no callback runs, updated_at stays, and
# what was encrypted comes back byte for byte.
class EncryptionKeySwap
  class NotReady < StandardError; end

  BATCH_SIZE = 200
  # Rows named in a report, by id, of those neither set of keys can read.
  UNREADABLE_SHOWN = 20

  # How many of one column's values each set of keys wrote.
  class Count
    attr_reader :first, :second, :unreadable, :unreadable_ids

    def initialize
      @first = @second = @unreadable = 0
      @unreadable_ids = []
    end

    def add(keys, id)
      case keys
      when :first then @first += 1
      when :second then @second += 1
      when :unreadable
        @unreadable += 1
        @unreadable_ids << id if @unreadable_ids.size < UNREADABLE_SHOWN
      end
    end
  end

  class << self
    # Every model with an encrypted column, found rather than listed so a new one can't be missed.
    # EncryptionCheck goes last, in finish!. A gem can bring a model whose table we don't have.
    def models
      Rails.application.eager_load!
      ActiveRecord::Base.descendants.select { |model| encrypted?(model) && model != EncryptionCheck }.sort_by(&:name)
    end

    # Re-encrypts the next rows after an id. Returns the last id it looked at, or nil at the end.
    # Safe to repeat, and to run twice at once.
    def reencrypt_batch(model, after: 0)
      require_second_keys!
      rows = stored_rows(model, after)
      rows.each { |id, values| values.each { |column, stored| reencrypt(model, id, column, stored) } }
      rows.last&.first
    end

    # { "Entry" => { body: Count, ... }, ... }, from reading and decrypting everything.
    def tally
      models.to_h { |model| [model.name, tally_model(model)] }
    end

    # Reads everything again, then moves EncryptionCheck's row. From then on the second keys aren't
    # needed, and a server that has only those won't start.
    def finish!
      require_second_keys!
      counts = tally
      left = counts.values.flat_map(&:values).sum { |count| count.second + count.unreadable }
      raise NotReady, "#{left} values are not readable with the first keys alone. Nothing was changed." if left.positive?

      reencrypt_batch(EncryptionCheck)
      check = tally_model(EncryptionCheck).values
      raise NotReady, "The encryption check did not move to the first keys." if check.empty? || check.any? { |count| count.first.zero? }

      counts
    end

    # A short code for each key a set holds, to compare two servers without showing a key.
    def key_codes
      { first: codes(&:scheme), second: codes { |type| type.previous_schemes.first } }
    end

    # :first, :second or :unreadable; nil when there is nothing encrypted to read.
    def keys_for(type, column_default, stored)
      return if stored.nil? || stored == column_default
      return :first if decrypt(type.scheme, stored)

      type.previous_schemes.any? { |scheme| decrypt(scheme, stored) } ? :second : :unreadable
    end

    private

    def encrypted?(model)
      model.encrypted_attributes.present? && model.base_class? && model.table_exists?
    end

    def require_second_keys!
      return if User.type_for_attribute(:user_key).previous_schemes.any?

      raise NotReady, "The second encryption keys are not set, so there is nothing to move from."
    end

    def tally_model(model)
      counts = model.encrypted_attributes.index_with { Count.new }
      after = 0
      while (rows = stored_rows(model, after)).any?
        rows.each do |id, values|
          values.each do |column, stored|
            keys = keys_for(model.type_for_attribute(column), model.columns_hash[column.to_s].default, stored)
            counts[column].add(keys, id) if keys
          end
        end
        after = rows.last.first
      end
      counts
    end

    # [[id, { column => stored text }], ...]. select_rows, because pluck would decrypt.
    def stored_rows(model, after)
      columns = model.encrypted_attributes.to_a
      connection = model.connection
      selected = columns.map { |column| "#{connection.quote_column_name(column)}::text" }
      sql = model.unscoped.where(id: (after + 1)..).reorder(:id).limit(BATCH_SIZE).select(:id, *selected).to_sql
      connection.uncached { connection.select_rows(sql) }.map { |id, *stored| [id, columns.zip(stored).to_h] }
    end

    def reencrypt(model, id, column, stored)
      type = model.type_for_attribute(column)
      return unless keys_for(type, model.columns_hash[column.to_s].default, stored) == :second

      text = type.previous_schemes.lazy.filter_map { |scheme| decrypt(scheme, stored) }.first
      moved = encrypt(type, text)
      raise "#{model.name} #{id} #{column} did not read back after re-encryption" unless decrypt(type.scheme, moved) == text

      replace(model, id, column, stored, moved)
    end

    # Only if the column still holds what was read. If the writer saved it meanwhile, theirs stays,
    # and it was written with the first keys.
    def replace(model, id, column, stored, moved)
      connection = model.connection
      name = connection.quote_column_name(column)
      connection.update("UPDATE #{model.quoted_table_name} SET #{name} = #{connection.quote(moved)} " \
                        "WHERE id = #{id.to_i} AND #{name}::text = #{connection.quote(stored)}")
    end

    def decrypt(scheme, stored)
      scheme.with_context { ActiveRecord::Encryption.encryptor.decrypt(stored, key_provider: scheme.key_provider) }
    rescue ActiveRecord::Encryption::Errors::Base
      nil
    end

    def encrypt(type, text)
      type.with_context do
        ActiveRecord::Encryption.encryptor.encrypt(text, key_provider: type.key_provider,
                                                         cipher_options: { deterministic: type.deterministic? })
      end
    end

    # EncryptionCheck has one column of each kind.
    def codes
      { primary: :value, deterministic: :lookup }.transform_values do |column|
        scheme = yield EncryptionCheck.type_for_attribute(column)
        scheme && Digest::SHA256.hexdigest("encryption key code:#{scheme.key_provider.encryption_key.secret}").first(8)
      end
    end
  end
end
