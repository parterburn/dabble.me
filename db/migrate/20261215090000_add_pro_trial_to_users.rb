# A two-week PRO trial for web sign-ups (ProTrial): when it ends, and when the
# "your trial ends soon" email went out, so it goes once.
class AddProTrialToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :pro_trial_ends_at, :datetime
    add_column :users, :pro_trial_reminded_at, :datetime
  end
end
