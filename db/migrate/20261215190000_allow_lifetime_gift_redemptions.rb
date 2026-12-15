# A lifetime gift (Gift, "code:lifetime" in GIFT_CODES) never ends: its redemption has no expires_at.
class AllowLifetimeGiftRedemptions < ActiveRecord::Migration[8.1]
  def change
    change_column_null :gift_redemptions, :expires_at, true
  end
end
