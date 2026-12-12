# One entry per account per day, held by the database as well as Entry's validation (which two
# saves at the same moment can both pass). entries.date is UTC midnight for the day, so the day
# is date::date. Built concurrently so writing isn't blocked while it builds.
class AddOneEntryPerDayIndexToEntries < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  INDEX = "index_entries_on_user_id_and_day"

  def up
    doubled = select_value(<<~SQL).to_i
      SELECT COUNT(*) FROM (SELECT 1 FROM entries GROUP BY user_id, date::date HAVING COUNT(*) > 1) doubled
    SQL
    raise "#{doubled} day(s) still have more than one entry. Merge them before this index." if doubled.positive?

    # A build that failed partway leaves an invalid index behind; start over.
    remove_index :entries, name: INDEX, algorithm: :concurrently, if_exists: true
    add_index :entries, "user_id, (date::date)", unique: true, name: INDEX, algorithm: :concurrently
  end

  def down
    remove_index :entries, name: INDEX, algorithm: :concurrently, if_exists: true
  end
end
