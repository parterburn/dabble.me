require 'rails_helper'

# dabble.me/gift/<code>: PRO free for a year, some months or life, for a code listed in GIFT_CODES (Gift).
RSpec.describe 'Gift links', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { 'a long password' }

  around do |example|
    previous = ENV['GIFT_CODES']
    ENV['GIFT_CODES'] = 'Family2026, friends:2, Forever:lifetime, crew:lifetime:1, pals:3months:300'
    example.run
  ensure
    ENV['GIFT_CODES'] = previous
  end

  def sign_up(email, gift_code: nil)
    params = { user: { email: email, password: password, password_confirmation: password } }
    params[:gift_code] = gift_code if gift_code
    post user_registration_path, params: params
  end

  describe 'the gift page' do
    it 'shows the gift sign-up form for a listed code, in any case' do
      get gift_path('FAMILY2026')

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("You've been given a year of PRO</h1>")
      expect(response.body).to include('$40 value')
      expect(response.body).to include('name="gift_code"')
      expect(response.body).to include('your entries stay yours (export included). You can subscribe at any time to restart PRO.')
      expect(response.body).to include('Claim my year of PRO')
    end

    it 'describes the gift in the link preview tags' do
      get gift_path('family2026')

      expect(response.body).to include(%(<meta content="You&#39;ve been given a year of Dabble Me PRO" property="og:title">))
      expect(response.body).to include('Dabble Me PRO, free for a year, a $40 value. No card needed.')
      expect(response.body).to include('/og/dabble-og-gift-3.jpg" property="og:image"')
    end

    it 'keeps the default link preview image on the regular sign-up' do
      get new_user_registration_path

      expect(response.body).to include('/og/dabble-og-3.jpg" property="og:image"')
      expect(response.body).not_to include('dabble-og-gift')
    end

    it 'sends an unknown code to the regular sign-up, saying the code is no longer valid' do
      get gift_path('nope')

      expect(response).to redirect_to(new_user_registration_path)
      expect(flash[:alert]).to eq('That gift code is no longer valid.')
    end

    it 'treats every code as invalid when GIFT_CODES is unset' do
      ENV['GIFT_CODES'] = nil
      get gift_path('family2026')

      expect(response).to redirect_to(new_user_registration_path)
    end

    it 'leaves the regular sign-up page as it was' do
      get new_user_registration_path

      expect(response.body).to include('Create your free account')
      expect(response.body).not_to include('gift_code')
    end
  end

  describe 'signing up from it' do
    it 'grants a year of PRO' do
      sign_up('gifted@example.com', gift_code: 'family2026')

      user = User.find_by(email: 'gifted@example.com')
      expect(user.plan).to eq(Gift::PLAN)
      expect(user).to be_is_pro
      expect(user.gift_expires_at).to be_within(1.minute).of(1.year.from_now)
      expect(user.gift_redemption.code).to eq('family2026')
      expect(user.payments).to be_empty
      expect(user.frequency).to eq(User::EMAIL_DAYS)
      expect(flash[:notice]).to include('Your gift of PRO runs until')
    end

    it 'sends the welcome email once the gift is on the account, so it reads as PRO' do
      enqueued_plan = nil
      allow(UserMailer).to receive(:welcome_email).and_wrap_original do |original, user|
        enqueued_plan = user.reload.plan
        original.call(user)
      end

      sign_up('welcome@example.com', gift_code: 'family2026')

      expect(UserMailer).to have_received(:welcome_email).once
      expect(enqueued_plan).to eq(Gift::PLAN)
    end

    it 'still creates an account, on the usual trial, when the code stopped working before the form was sent' do
      sign_up('late@example.com', gift_code: 'retired')

      user = User.find_by(email: 'late@example.com')
      expect(user).to be_trial_pro
      expect(user.gift_redemption).to be_nil
      expect(flash[:alert]).to include('no longer valid, but you have PRO free until')
    end

    it 'stops a capped code once it has been used up' do
      %w[one two].each do |name|
        sign_up("#{name}@example.com", gift_code: 'friends')
        sign_out :user
      end

      get gift_path('friends')
      expect(response).to redirect_to(new_user_registration_path)

      sign_up('three@example.com', gift_code: 'friends')
      expect(User.find_by(email: 'two@example.com')).to be_gifted_pro
      expect(User.find_by(email: 'three@example.com')).not_to be_gifted_pro
    end

    it 'rechecks the cap when redeeming, for a code used up after it was looked up' do
      gift = Gift.find('friends')
      2.times { GiftRedemption.create!(user: FactoryBot.create(:user), code: 'friends', expires_at: 1.year.from_now) }
      user = FactoryBot.create(:user)

      expect(gift.redeem!(user)).to be(false)
      expect(user.reload).to be_is_free
      expect(GiftRedemption.where(code: 'friends').count).to eq(2)
    end

    it 'keeps the gift page when the form has an error' do
      post user_registration_path, params: {
        gift_code: 'family2026',
        user: { email: 'mismatch@example.com', password: password, password_confirmation: 'something else' }
      }

      expect(User.find_by(email: 'mismatch@example.com')).to be_nil
      expect(response.body).to include("You've been given a year of PRO</h1>")
    end
  end

  describe 'logging in to add the gift' do
    it 'remembers the gift page only when the person asks to log in' do
      get gift_path('family2026')
      expect(session['user_return_to']).to be_nil

      get gift_path('family2026', login: 1)
      expect(response).to redirect_to(new_user_session_path)
      expect(session['user_return_to']).to eq(gift_path('family2026'))
    end
  end

  describe 'GIFT_CODES' do
    it 'skips a code whose cap is mistyped rather than leaving it uncapped' do
      ENV['GIFT_CODES'] = 'open, typo:, words:abc, zero:0, ok:3'

      expect(Gift.all.map { |g| [g.code, g.limit] }).to eq([['open', nil], ['ok', 3]])
    end

    it 'reads :lifetime, alone or with a cap in either order, and skips anything else' do
      ENV['GIFT_CODES'] = 'year:5, life:lifetime, capped:LIFETIME:10, flipped:10:lifetime, ' \
                          'twice:lifetime:lifetime, caps:3:4, typo:lifetim, empty:lifetime:'

      expect(Gift.all.map { |g| [g.code, g.limit, g.lifetime?] }).to eq(
        [['year', 5, false], ['life', nil, true], ['capped', 10, true], ['flipped', 10, true]]
      )
    end
  end

  describe 'a code for some months' do
    it 'reads the months, alone or with a cap in either order, and skips a length it does not know' do
      ENV['GIFT_CODES'] = 'one:1month, three:3months:300, flipped:300:3Months, year:12months, ' \
                          'long:13months, zero:0months, both:3months:lifetime, twice:3months:6months, typo:3month5'

      expect(Gift.all.map { |g| [g.code, g.limit, g.months, g.name, g.value] }).to eq(
        [['one', nil, 1, 'one month of PRO', '$4'], ['three', 300, 3, 'three months of PRO', '$12'],
         ['flipped', 300, 3, 'three months of PRO', '$12'], ['year', nil, 12, 'a year of PRO', '$40']]
      )
    end

    it 'says how long it lasts on the page and in the link preview' do
      get gift_path('pals')

      expect(response.body).to include("You've been given three months of PRO</h1>", 'a $12 value', 'After three months your account moves to the free plan',
                                       'Claim my three months of PRO', 'You&#39;ve been given three months of Dabble Me PRO',
                                       '/og/dabble-og-gift-three-months.jpg" property="og:image"')
      expect(response.body).not_to include('a year of PRO')
    end

    it 'gives a new account three months of PRO with an email every day' do
      sign_up('pal@example.com', gift_code: 'pals')

      user = User.find_by(email: 'pal@example.com')
      expect(user.plan).to eq(Gift::PLAN)
      expect(user.gift_expires_at).to be_within(1.minute).of(3.months.from_now)
      expect(user.frequency).to eq(User::EMAIL_DAYS)
    end

    it 'gives an existing Free account the same three months, keeping its own email days' do
      user = FactoryBot.create(:user, frequency: ['Sun'], previous_frequency: %w[Mon Thu])
      sign_in user

      get gift_path('pals')
      expect(response.body).to include('This adds the three months of PRO to', 'Add my three months of PRO')

      post redeem_gift_path('pals')
      expect(flash[:notice]).to end_with('Choose your email days below.')
      expect(user.reload.gift_expires_at).to be_within(1.minute).of(3.months.from_now)
      expect(user.frequency).to eq(%w[Mon Thu])
    end

    it 'has a link preview picture in the repository for each length that names one' do
      %w[dabble-og-gift-three-months.jpg dabble-og-gift-3.jpg].each do |name|
        expect(Rails.public_path.join('og', name)).to exist
      end
    end
  end

  describe 'when signed in' do
    it 'lets a Free account add the gift' do
      user = FactoryBot.create(:user)
      sign_in user

      get gift_path('family2026')
      expect(response.body).to include('Add my year of PRO')

      post redeem_gift_path('family2026')
      expect(response).to redirect_to(edit_user_registration_path)
      expect(user.reload).to be_gifted_pro
    end

    it 'offers a gifted account the checkout buttons on the subscribe page' do
      user = FactoryBot.create(:user, plan: Gift::PLAN)
      GiftRedemption.create!(user: user, code: 'family2026', expires_at: 1.month.from_now)
      sign_in user

      get subscribe_path

      expect(response.body).to include(checkout_path(plan: 'yearly'))
      expect(response.body).to include("Your gift of PRO runs until #{user.gift_expires_on}.")
    end

    it "doesn't touch an account that already pays for PRO" do
      user = FactoryBot.create(:user, plan: 'PRO Yearly PayHere')
      sign_in user

      post redeem_gift_path('family2026')

      expect(response).to redirect_to(root_path)
      expect(user.reload.plan).to eq('PRO Yearly PayHere')
      expect(user.gift_redemption).to be_nil
    end

    it 'allows one gift per account, even after the year is up' do
      user = FactoryBot.create(:user)
      GiftRedemption.create!(user: user, code: 'family2026', expires_at: 1.day.ago)
      sign_in user

      post redeem_gift_path('family2026')

      expect(flash[:alert]).to eq('This account has already used a gift of PRO.')
      expect(user.reload).to be_is_free
    end
  end

  describe 'a lifetime code' do
    it 'shows PRO for life on the page and in the link preview' do
      get gift_path('forever')

      expect(response.body).to include("You've been given PRO for life</h1>")
      expect(response.body).to include('Claim PRO for life')
      expect(response.body).to include('nothing to renew')
      expect(response.body).not_to include('After a year')
      expect(response.body).to include(%(<meta content="You&#39;ve been given Dabble Me PRO for life" property="og:title">))
      expect(response.body).to include('/og/dabble-og-gift-lifetime.jpg" property="og:image"')
    end

    it 'grants PRO that never expires, and stays out of paid metrics' do
      sign_up('life@example.com', gift_code: 'forever')

      user = User.find_by(email: 'life@example.com')
      expect(user.plan).to eq(Gift::LIFETIME_PLAN)
      expect(user).to be_gifted_pro
      expect(user).to be_lifetime_gift
      expect(user.gift_redemption.expires_at).to be_nil
      expect(flash[:notice]).to eq('Welcome to Dabble Me! Your gift of PRO is yours for life.')
      expect(User.paid_pro).to be_empty
      expect(RevenueMetrics.current.subscribers).to be_empty

      travel_to(5.years.from_now) { UserDowngradeExpiredWorker.new.perform }
      expect(user.reload.plan).to eq(Gift::LIFETIME_PLAN)
    end

    it 'counts toward its cap' do
      sign_up('first@example.com', gift_code: 'crew')
      sign_out :user

      get gift_path('crew')
      expect(response).to redirect_to(new_user_registration_path)
    end

    it 'turns a running year gift into PRO for life' do
      user = FactoryBot.create(:user, plan: Gift::PLAN)
      GiftRedemption.create!(user: user, code: 'family2026', expires_at: 3.months.from_now)
      sign_in user

      get gift_path('forever')
      expect(response.body).to include('Add PRO for life')

      post redeem_gift_path('forever')
      expect(response).to redirect_to(edit_user_registration_path)
      expect(flash[:notice]).to eq('Enjoy! Your gift of PRO is yours for life. Choose your email days below.')
      expect(user.reload.plan).to eq(Gift::LIFETIME_PLAN)
      expect(user.gift_redemption.reload).to have_attributes(code: 'forever', expires_at: nil)
      expect(GiftRedemption.where(user: user).count).to eq(1)
    end

    it 'can follow a year gift that has ended' do
      user = FactoryBot.create(:user)
      GiftRedemption.create!(user: user, code: 'family2026', expires_at: 1.day.ago)
      sign_in user

      post redeem_gift_path('forever')

      expect(user.reload).to be_lifetime_gift
    end

    it "isn't taken twice, and a year gift can't replace it" do
      user = FactoryBot.create(:user, plan: Gift::LIFETIME_PLAN)
      GiftRedemption.create!(user: user, code: 'forever', expires_at: nil)

      expect(Gift.find('crew').redeem!(user)).to be(false)
      expect(Gift.find('family2026').redeem!(user)).to be(false)
      expect(user.reload.gift_redemption).to have_attributes(code: 'forever', expires_at: nil)
    end

    it "doesn't touch an account that pays for PRO" do
      user = FactoryBot.create(:user, plan: 'PRO Yearly PayHere')

      expect(Gift.find('forever').redeem!(user)).to be(false)
      expect(user.reload.plan).to eq('PRO Yearly PayHere')
    end

    it 'shows no checkout to a lifetime gift, on the subscribe page or at checkout' do
      user = FactoryBot.create(:user, plan: Gift::LIFETIME_PLAN)
      GiftRedemption.create!(user: user, code: 'forever', expires_at: nil)
      sign_in user

      get subscribe_path
      expect(response.body).not_to include(checkout_path(plan: 'yearly'))

      post checkout_path(plan: 'yearly')
      expect(response).to redirect_to(settings_path)

      get edit_user_registration_path
      expect(response.body).to include('Your gift of PRO is yours for life.')
    end
  end

  describe 'a week before it ends' do
    def gifted(expires_at:, **attrs)
      FactoryBot.create(:user, plan: Gift::PLAN, **attrs).tap do |user|
        GiftRedemption.create!(user: user, code: 'pals', expires_at: expires_at)
      end
    end

    def reminders
      ActionMailer::Base.deliveries.select { |mail| mail.subject.start_with?('Your gift of Dabble Me PRO ends') }
    end

    before { ActionMailer::Base.deliveries.clear }

    it 'emails once, with how much they have written' do
      due = gifted(expires_at: 6.days.from_now)
      2.times { |n| FactoryBot.create(:entry, user: due, date: n.days.ago) }
      later = gifted(expires_at: 8.days.from_now)

      2.times { UserDowngradeExpiredWorker.new.perform }

      expect(reminders.map(&:to)).to eq([[due.email]])
      expect(reminders.first.text_part.body.to_s).to include("You've written 2 entries", "ends on #{due.gift_expires_on}", 'https://test/subscribe')
      expect(due.gift_redemption.reload.reminded_at).to be_present
      expect(due.reload.plan).to eq(Gift::PLAN)
      expect(later.gift_redemption.reload.reminded_at).to be_nil
    end

    it 'says nothing about entries to someone who has written none' do
      gifted(expires_at: 6.days.from_now)
      UserDowngradeExpiredWorker.new.perform
      expect(reminders.first.text_part.body.to_s).not_to include('written')
    end

    it 'leaves out lifetime gifts, people who subscribed and accounts being deleted' do
      life = FactoryBot.create(:user, plan: Gift::LIFETIME_PLAN)
      GiftRedemption.create!(user: life, code: 'forever', expires_at: nil)
      gifted(expires_at: 6.days.from_now).update!(plan: 'PRO Yearly PayHere')
      gifted(expires_at: 6.days.from_now, deleted_at: Time.current)

      UserDowngradeExpiredWorker.new.perform

      expect(reminders).to be_empty
    end

    it "tries again on the next run when the email couldn't be sent" do
      user = gifted(expires_at: 6.days.from_now)
      allow(UserMailer).to receive(:gift_ending).and_raise(Net::ReadTimeout)
      UserDowngradeExpiredWorker.new.perform
      expect(user.gift_redemption.reload.reminded_at).to be_nil

      allow(UserMailer).to receive(:gift_ending).and_call_original
      UserDowngradeExpiredWorker.new.perform
      expect(reminders.size).to eq(1)
    end
  end

  describe 'when the gift is over' do
    it 'moves the account back to Free, leaving gifts still running and paid plans alone' do
      lapsed = FactoryBot.create(:user, plan: Gift::PLAN)
      GiftRedemption.create!(user: lapsed, code: 'family2026', expires_at: 1.hour.ago)
      running = FactoryBot.create(:user, plan: Gift::PLAN)
      GiftRedemption.create!(user: running, code: 'family2026', expires_at: 1.month.from_now)
      # Subscribed after a gift: the paid plan is in charge now.
      subscribed = FactoryBot.create(:user, plan: 'PRO Yearly PayHere')
      GiftRedemption.create!(user: subscribed, code: 'family2026', expires_at: 1.hour.ago)
      FactoryBot.create(:payment, user: subscribed, amount: 40, date: 1.week.ago)

      UserDowngradeExpiredWorker.new.perform

      expect(lapsed.reload.plan).to eq('Free')
      expect(ActionMailer::Base.deliveries.map(&:subject)).to include('Your gift of Dabble Me PRO has ended')
      expect(running.reload.plan).to eq(Gift::PLAN)
      expect(subscribed.reload.plan).to eq('PRO Yearly PayHere')
    end

    it 'keeps gifted accounts out of revenue and the paid PRO counts' do
      FactoryBot.create(:user, plan: Gift::PLAN)

      expect(RevenueMetrics.current.subscribers).to be_empty
      expect(User.paid_pro).to be_empty
      expect(User.gifted.pro_only.count).to eq(1)
    end
  end
end
