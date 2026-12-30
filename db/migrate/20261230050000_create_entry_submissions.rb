# Which saves from the iPhone app have already gone in (EntrySubmission): the app sends an entry
# written offline again until it hears back, and the same one must never be added twice.
class CreateEntrySubmissions < ActiveRecord::Migration[8.1]
  def change
    create_table :entry_submissions do |t|
      t.references :user, type: :integer, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :entry, type: :integer, foreign_key: { on_delete: :nullify }
      t.uuid :client_key, null: false
      t.datetime :created_at, null: false
      t.index %i[user_id client_key], unique: true
    end
  end
end
