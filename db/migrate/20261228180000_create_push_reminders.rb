# The daily reminder on an Android phone (PushReminder): one row for each browser it's on in,
# gone with that browser's sign-in.
class CreatePushReminders < ActiveRecord::Migration[8.1]
  def change
    create_table :push_reminders do |t|
      t.references :user, type: :integer, null: false, foreign_key: { on_delete: :cascade }
      t.references :user_session, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.text :endpoint, null: false
      t.string :endpoint_digest, null: false, index: { unique: true }
      t.text :p256dh_key, null: false
      t.text :auth_key, null: false
      t.integer :hour, null: false
      t.date :last_sent_on
      t.timestamps
    end
  end
end
