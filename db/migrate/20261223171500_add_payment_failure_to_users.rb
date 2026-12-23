# A PRO renewal Stripe couldn't charge and is still retrying (FailedPayment).
class AddPaymentFailureToUsers < ActiveRecord::Migration[8.1]
  def change
    change_table :users, bulk: true do |t|
      t.datetime :payment_failed_at
      t.string :payment_failed_invoice_id
      t.text :payment_failed_url
      t.datetime :payment_last_try_at
    end
  end
end
