# Every PRO account can reflect on an entry on the web (User#can_ai?). ai_opt_in stays for a Free
# account an admin gives it to; this is for a PRO account an admin takes it from.
class AddAiOptOutToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :ai_opt_out, :boolean, default: false, null: false
  end
end
