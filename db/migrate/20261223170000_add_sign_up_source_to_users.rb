# More on where a web sign-up came from (SignUpSource), beside users.referrer: the link's
# utm_campaign and the first page opened. Accounts from before this stay NULL.
class AddSignUpSourceToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :signup_campaign, :string
    add_column :users, :signup_landing_page, :string
  end
end
