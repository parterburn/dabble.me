# When the "your gift ends soon" email went out (UserDowngradeExpiredWorker), so it goes once.
class AddRemindedAtToGiftRedemptions < ActiveRecord::Migration[8.1]
  def change
    add_column :gift_redemptions, :reminded_at, :datetime
  end
end
