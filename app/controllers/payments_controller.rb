class PaymentsController < ApplicationController
  before_action :authenticate_user!
  before_action :authenticate_admin!

  skip_before_action :authenticate_user!, only: [:payment_notify]
  skip_before_action :authenticate_admin!, only: [:success, :checkout, :chosen_plan, :billing, :cancel, :confirm_cancel, :payment_notify]
  skip_before_action :verify_authenticity_token, only: [:success, :checkout, :billing, :payment_notify]
  # No new subscriptions once a closing is announced. Billing and webhooks carry on.
  before_action :refuse_when_closing, only: [:checkout, :chosen_plan]
  # PRO for life as a gift (Gift): there's nothing to buy.
  before_action :refuse_lifetime_gift, only: [:checkout, :chosen_plan]

  def index
    payments = Payment.all
    if params[:user_id].present?
      user_id = params[:user_id].to_s.strip
      # Rails casts a non-numeric ID to nil, which would list the userless payments.
      payments = user_id.match?(/\A\d+\z/) ? payments.where(user_id: user_id) : payments.none
      @filter_user = User.find_by(id: user_id) if user_id.match?(/\A\d+\z/)
    end
    if params[:email].present?
      # Webhook payments put the payer's email in the comment, so this also
      # finds payments whose user was deleted or never matched.
      email = "%#{Payment.sanitize_sql_like(params[:email].strip.downcase)}%"
      payments = payments.left_joins(:user).where("users.email ILIKE :email OR payments.comments ILIKE :email", email: email)
    end

    @payments_count = payments.count
    @cash_total = payments.sum(:amount)
    params[:per] ||= 100
    @paginated_payments = payments.includes(:user).order("payments.date DESC, payments.id DESC").page(params[:page]).per(params[:per])
  end

  def new
    @payment = Payment.new
  end

  def create
    @payment = Payment.new(payment_params)
    user, error = form_user
    @payment.user_id = user.id if user
    @payment.errors.add(:base, error) if error

    if error.nil? && @payment.save
      # Set the plan first: every update of a Free user resets their
      # frequency to Sundays, which would undo the restore below.
      user.update(user_params) if user.present? && user_params[:plan].present?
      if user.present? && send_thanks?
        user.send_upgrade_email!
        flash[:notice] = "Payment added successfully & upgrade email was sent!"
      else
        flash[:notice] = "Payment added successfully!"
      end
      redirect_to payments_path
    else
      render 'new', status: :unprocessable_content
    end
  end

  def edit
    @payment = Payment.find(params[:id])
  end

  def update
    @payment = Payment.find(params[:id])
    previous_user_id = @payment.user_id
    user, error = form_user(previous_user_id)
    @payment.assign_attributes(payment_params)
    @payment.user_id = user.id if user
    @payment.errors.add(:base, error) if error
    # The form prefills plan and billing IDs from the payment's current user,
    # so when the payment moves to someone else those values are the old
    # user's. Copying them would leave two users sharing a stripe_id, and
    # Stripe webhooks and DeleteUserJob would then act on the wrong account.
    moving_to_new_user = user.present? && user.id != previous_user_id

    if error.nil? && @payment.save
      if moving_to_new_user
        flash[:notice] = "Payment moved to #{user.email}. Their plan and billing IDs were not changed; edit the payment again to change them."
      else
        user.update(user_params) if user.present? && user_params[:plan].present?
        flash[:notice] = "Payment successfully updated!"
      end
      redirect_to payments_path
    else
      render 'edit', status: :unprocessable_content
    end
  end

  def destroy
    @payment = Payment.find(params[:id])
    @payment.destroy
    flash[:notice] = 'Payment deleted successfully.'
    redirect_to payments_path
  end

  def payment_notify
    # Gumroad pings every product on this seller account. Only the Dabble Me
    # subscription is a journal payment; other products are acknowledged and
    # are not stored or reported.
    if non_dabble_gumroad_ping?
      head :ok, content_type: 'text/html'
      return
    end

    processed_params = if payhere? && valid_payhere_signature?
      process_payhere
    elsif gumroad?
      process_gumroad
    elsif paypal?
      process_paypal
    end

    # Lifetime outlasts a legacy subscription still renewing (or ending) alongside it: the
    # payment is recorded above, the plan stays.
    processed_params = processed_params.except(:plan) if processed_params && @user&.lifetime_pro?

    if processed_params && @user.present?
      @user.update(processed_params)
      if @user.plan_previous_change&.first == "Free"
        begin # upgrade happened, set frequency back + send thanks
          @user.update(frequency: @user.previous_frequency) if @user.previous_frequency.any?
          # UserMailer.thanks_for_paying(@user).deliver_later
        rescue StandardError => e
          Sentry.set_user(id: @user.id, email: @user.email)
          Sentry.set_tags(plan: @user.plan)
          Sentry.capture_exception(e)
        end
      end
    elsif processed_params && params[:event] != "subscription.cancelled"
      UserMailer.no_user_here(params.permit!.to_h, provider: @provider, reason: @refund_reason, user_id: @refund_user&.id).deliver_later
    else
      Sentry.capture_message("Payment notification not processed", level: :info, extra: { provider: @provider, event: params[:event].to_s.first(100) })
    end
    head :ok, content_type: 'text/html'
  end

  def checkout
    Stripe.api_key = ENV['STRIPE_API_KEY']
    return checkout_lifetime if params[:plan] == "lifetime"

    apple = AppStore::Entitlement.active_subscription(current_user)
    if current_user.lifetime_pro?
      redirect_to settings_path, notice: "You have Dabble Me PRO for life, so there's nothing more to buy."
    elsif apple&.renewing?
      # Already paying through the App Store: a second subscription here would bill twice.
      # (Once it's cancelled there, with time left, switching to the web is allowed.)
      redirect_to settings_path, notice: "You subscribe to PRO through the App Store. Manage it on your iPhone in Settings → your name → Subscriptions."
    elsif current_user.stripe_id? && Stripe::Subscription.list(customer: current_user.stripe_id, status: 'active').data.any?
      redirect_to billing_path
    elsif current_user.email !~ User::VALID_EMAIL_REGEX
      redirect_to root_path, alert: "Your email address is not valid. Please update your email address in your account settings."
    else
      url = Rails.env.development? ? "http://localhost:3000" : "https://#{ENV['MAIN_DOMAIN']}"
      stripe_params = {
        line_items: [{
          price: params['plan'] == "yearly" ? ENV['STRIPE_YEARLY_PLAN'] : ENV['STRIPE_MONTHLY_PLAN'],
          quantity: 1,
        }],
        client_reference_id: current_user.id,
        mode: 'subscription',
        subscription_data: { metadata: { dabble_id: current_user.id } },
        # Stripe Tax (registered in Colorado only; prices are tax-inclusive, so totals don't change).
        automatic_tax: { enabled: true },
        billing_address_collection: 'auto',
        success_url: "#{url}/success?session_id={CHECKOUT_SESSION_ID}",
        cancel_url: @checkout_cancel_url || request.referrer
      }
      stripe_params = current_user.stripe_id? ? stripe_params.merge(customer: current_user.stripe_id, customer_update: { address: 'auto' }) : stripe_params.merge(customer_email: current_user.email)
      session = Stripe::Checkout::Session.create(stripe_params)
      redirect_to session.url, allow_other_host: true
    end
  end

  # A plan picked on the pricing page while signed out: RegistrationsController#new keeps this
  # path, and signing up or in comes here, on to Stripe. Leaving Stripe goes to the pricing page,
  # not back to the sign-in page this came from.
  def chosen_plan
    # Signed in to an account that already pays: its PRO page, not a second subscription.
    paying = current_user.is_pro? && !current_user.complimentary_pro?
    return redirect_to(subscribe_path) if paying && params[:plan] != "lifetime"

    @checkout_cancel_url = subscribe_url
    checkout
  end

  def success
    if params[:session_id].present?
      Stripe.api_key = ENV['STRIPE_API_KEY']
      session = Stripe::Checkout::Session.retrieve(params[:session_id])
      paid = session.present? &&
             session.status == 'complete' &&
             session.payment_status == 'paid'
      mine = session.present? && session.client_reference_id.present? && session.client_reference_id.to_s == current_user.id.to_s
      if mine && StripeLifetime.lifetime_session?(session)
        return lifetime_success(session)
      elsif paid && mine && session.try(:mode) != 'payment' && subscription_running?(session)
        plan = session.amount_total.to_i > 1000 ? 'PRO Yearly PayHere' : 'PRO Monthly PayHere'
        # Under the account lock (it reloads the row), so a Lifetime purchase that committed
        # while Stripe was asked isn't overwritten by this plan.
        current_user.with_lock do
          current_user.update(stripe_id: session.customer, plan: plan) unless current_user.lifetime_pro?
        end
      end
    end
    redirect_to root_path
  end

  # Settings → Cancel subscription, for a dabble.me (Stripe) subscriber: before Stripe's cancel
  # page, Lifetime is offered once more. The subscription is cancelled on Stripe's page.
  def cancel
    @subscription = cancellable_subscription
    return redirect_to(billing_path) unless @subscription

    @lifetime = StripeLifetime.display_price unless site_closure
    @paid_through = WebSubscription.period_end(@subscription)
  end

  # "Continue to cancel": Stripe's own cancel page for that subscription.
  def confirm_cancel
    subscription = cancellable_subscription
    return redirect_to(billing_path) unless subscription

    WebSubscription.forget(current_user)
    portal = Stripe::BillingPortal::Session.create({
      customer: current_user.stripe_id,
      return_url: "#{request.base_url}/settings",
      flow_data: {
        type: "subscription_cancel",
        subscription_cancel: { subscription: subscription.id },
        after_completion: { type: "redirect", redirect: { return_url: "#{request.base_url}/settings" } }
      }
    })
    redirect_to portal.url, allow_other_host: true
  rescue Stripe::StripeError => e
    Sentry.capture_exception(e, extra: { user_id: current_user.id, context: "PaymentsController#confirm_cancel" })
    redirect_to billing_path
  end

  def billing
    if current_user && current_user.stripe_id.present?
      Stripe.api_key = ENV['STRIPE_API_KEY']
      WebSubscription.forget(current_user)

      session = Stripe::BillingPortal::Session.create({
        customer: current_user.stripe_id,
        return_url: "https://dabble.me/settings"
      })

      if session.present?
        redirect_to session.url, allow_other_host: true
      else
        redirect_to "https://billing.stripe.com/p/login/3cs3fp4T0gl2cik7ss?prefilled_email=#{current_user.email}", allow_other_host: true
      end
    elsif current_user && current_user.plan_type_unlinked == "Stripe"
      redirect_to "https://billing.stripe.com/p/login/3cs3fp4T0gl2cik7ss?prefilled_email=#{current_user.email}", allow_other_host: true
    elsif current_user && current_user.plan_type_unlinked == "Gumroad"
      redirect_to "https://gumroad.com/login", allow_other_host: true
    elsif current_user && current_user.plan_type_unlinked == "PayPal"
      redirect_to "https://www.paypal.com/myaccount/autopay/", allow_other_host: true
    elsif current_user && current_user.plan_type_unlinked == "Apple"
      redirect_to "https://apps.apple.com/account/subscriptions", allow_other_host: true
    else
      redirect_to subscribe_path
    end
  end

  private

  # A one-time payment for Lifetime (StripeLifetime). Allowed alongside a subscription: a
  # Stripe one is ended after the payment, and an App Store one the person cancels on their
  # iPhone (the success page says so).
  # The account's renewing Stripe subscription, if any (not one already set to end).
  def cancellable_subscription
    return nil if current_user.stripe_id.blank? || current_user.lifetime_pro?

    Stripe::Subscription.list(customer: current_user.stripe_id, limit: 20).data
                        .find { |s| %w[active trialing].include?(s.status) && !s.cancel_at_period_end }
  rescue Stripe::StripeError => e
    Sentry.capture_exception(e, extra: { user_id: current_user.id, context: "PaymentsController#cancellable_subscription" })
    nil
  end

  def checkout_lifetime
    if current_user.lifetime_pro?
      redirect_to settings_path, notice: "You have Dabble Me PRO for life, so there's nothing more to buy."
    elsif !StripeLifetime.available?
      redirect_to subscribe_path, alert: "Lifetime isn't available right now. Please try again later."
    elsif current_user.email !~ User::VALID_EMAIL_REGEX
      redirect_to root_path, alert: "Your email address is not valid. Please update your email address in your account settings."
    else
      url = Rails.env.development? ? "http://localhost:3000" : "https://#{ENV['MAIN_DOMAIN']}"
      session = Stripe::Checkout::Session.create(
        StripeLifetime.checkout_params(current_user, base_url: url, cancel_url: @checkout_cancel_url || request.referrer.presence || "#{url}/subscribe")
      )
      redirect_to session.url, allow_other_host: true
    end
  end

  # Gumroad and PayPal bill on their own; Lifetime replaces the plan that pointed at them.
  LEGACY_BILLING = {
    "Gumroad" => "https://gumroad.com/login",
    "PayPal" => "https://www.paypal.com/myaccount/autopay/"
  }.freeze

  # Whether the subscription a Checkout Session started still runs. The session stays "complete"
  # and "paid" after it's cancelled, so an old success link would otherwise bring PRO back.
  def subscription_running?(session)
    session.subscription.present? && %w[active trialing].include?(Stripe::Subscription.retrieve(session.subscription).status)
  end

  def lifetime_success(session)
    legacy = current_user.plan_type_unlinked if current_user.is_pro?
    user = StripeLifetime.fulfill!(session)
    if user && !user.lifetime_pro?
      # An old success link, opened after the money went back (StripeLifetime::Returns).
      return redirect_to(settings_path, notice: "That Lifetime payment was refunded or disputed, so it no longer includes PRO. Questions? Email hello@#{ENV['MAIN_DOMAIN']}.")
    end
    unless user
      # Not paid yet (a slower payment method): the webhook grants it once Stripe has the money.
      return redirect_to(settings_path, notice: "Thanks! Your Lifetime plan starts as soon as your payment clears.")
    end

    notice = "Welcome to Dabble Me PRO. It's yours for life, with no renewals."
    if (apple = AppStore::Entitlement.subscription_to_cancel(user))
      before = apple.expires_at && " before #{apple.expires_at.to_date.to_fs(:long)}"
      notice += " Your App Store subscription is still set to renew: cancel it on your iPhone in Settings → your name → Subscriptions#{before}."
    end
    if LEGACY_BILLING.key?(legacy)
      notice += " Your #{legacy} subscription keeps renewing until you cancel it at #{LEGACY_BILLING[legacy]}."
    end
    redirect_to settings_path, notice: notice
  end

  def refuse_lifetime_gift
    return unless current_user&.lifetime_gift?

    redirect_to settings_path, notice: "Your gift of Dabble Me PRO is yours for life, so there's nothing to buy."
  end

  # Short product id of the Dabble Me subscription. Gumroad's other products
  # on this seller account are not journal payments.
  DABBLE_GUMROAD_SHORT_PRODUCT_ID = 'sFmOD'.freeze

  def gumroad?
    params[:email].present? &&
      ENV['GUMROAD_SELLER_ID'].present? &&
      ENV['GUMROAD_PRODUCT_ID'].present? &&
      ActiveSupport::SecurityUtils.secure_compare(params[:seller_id].to_s, ENV['GUMROAD_SELLER_ID'].to_s) &&
      ActiveSupport::SecurityUtils.secure_compare(params[:product_id].to_s, ENV['GUMROAD_PRODUCT_ID'].to_s)
  end

  # A Gumroad sale, refund, or dispute for a product other than Dabble Me.
  # Blank short ids stay on the existing product-id check. PayHere and PayPal
  # notifications do not carry this field. The ping is not stored or reported.
  def non_dabble_gumroad_ping?
    short_id = params[:short_product_id].to_s
    return false if short_id.blank? || short_id == DABBLE_GUMROAD_SHORT_PRODUCT_ID
    return false if payhere? || paypal?

    given = params[:seller_id].to_s
    seller = ENV['GUMROAD_SELLER_ID'].to_s
    return false if seller.blank? || given.bytesize != seller.bytesize

    ActiveSupport::SecurityUtils.secure_compare(given, seller)
  end

  def paypal?
    params[:item_name].present? &&
      params[:item_name].include?('Dabble Me') &&
      params[:payment_status].present? &&
      params[:payment_status] == "Completed" &&
      ENV['PAYPAL_SELLER_ID'].present? &&
      ActiveSupport::SecurityUtils.secure_compare(params[:receiver_id].to_s, ENV['PAYPAL_SELLER_ID'].to_s)
  end

  def payhere?
    params[:customer].present? &&
      (params[:plan].present? && params[:plan][:name].include?("Dabble Me"))
  end

  def process_payhere
    @provider = "PayHere"
    @user = User.find_by(payhere_id: params[:customer][:id])
    @user ||= User.find_by(email: params[:customer][:email].downcase)
    if @user.nil?
      reason = "No account has PayHere customer ID #{params[:customer][:id]} or the email #{params[:customer][:email]} (event: #{params[:event]})."
      reason += " The payment failed, so there may be nothing to refund." if params[:event] == "payment.failed"
      explain_refund(reason)
    end

    if params[:event] == "payment.failed"
      # Sentry.capture_message("Failed payment", level: :info, extra: { provider: @provider, event: params[:event].to_s.first(100) })
      { payhere_id: params[:customer][:id] }
    elsif params[:event] == "payment.success"
      if @user.present? && @user.payments.last&.date&.to_date != Date.today
        paid = params[:plan][:qty].present? && params[:plan][:qty].positive? ? params[:plan][:price] * params[:plan][:qty] : params[:plan][:price]
        frequency = params[:plan][:billing_interval] == "month" ? "Monthly" : "Yearly"
        Payment.create(user_id: @user.id, comments: "PayHere #{frequency} from #{params[:customer][:email]}", date: Time.now.strftime("%Y-%m-%d").to_s, amount: paid)
        { plan: "PRO #{frequency} PayHere", payhere_id:  params[:customer][:id] }
      else
        { payhere_id: params[:customer][:id] }
      end
    else # params[:event].in?(["subscription.cancelled", "subscription.created"])
      { payhere_id: params[:customer][:id] }
    end
  end

  # Gumroad is closed to new subscribers, and its pings aren't signed, so only
  # renewals of an existing Gumroad subscription are recorded:
  #  - a user on a Gumroad plan, matched by Gumroad purchaser ID or email, or
  #  - a lapsed one (downgraded to Free by UserDowngradeExpiredWorker), matched
  #    by purchaser ID; their PRO plan comes back.
  # Anything else, including a Free user's first purchase or a PRO user on
  # another provider, goes to the "[REFUND REQUIRED]" email for a manual look.
  def process_gumroad
    @provider = "Gumroad"
    purchaser_id = params[:purchaser_id].to_s
    email = params[:email].to_s.downcase
    by_id = User.find_by(gumroad_id: purchaser_id) if purchaser_id.present?
    matched = by_id || (User.find_by(email: email) if email.present?)
    on_gumroad = matched&.plan.to_s.match?(/gumroad/i)
    lapsed = matched.present? && matched == by_id && matched.plan == "Free"
    @user = matched if on_gumroad || lapsed
    explain_refund(gumroad_refusal(matched, by_id, purchaser_id, email), matched) if @user.nil?

    paid = params[:price].to_f / 100
    if params[:recurrence].present?
      frequency = params[:recurrence].titleize
    else
      frequency = paid.to_i > 10 ? 'Yearly' : 'Monthly'
    end

    if @user.present? && @user.payments.count > 0 && @user.payments.last.date.to_date === Time.now.to_date
      # duplicate, don't send
      { gumroad_id: purchaser_id }.compact_blank
    elsif @user.present?
      Payment.create(user_id: @user.id, comments: "Gumroad #{frequency} from #{params[:email]}", date: Time.now.strftime("%Y-%m-%d").to_s, amount: paid )
      { plan: "PRO #{frequency} Gumroad", gumroad_id: purchaser_id }.compact_blank
    else
      { error: "No eligible Gumroad user" }
    end
  end

  # PayPal is closed to new subscribers. PayPal notifications are not verified
  # with PayPal, so only users already on the legacy PayPal plan can record a
  # renewal, and their plan is never changed here. Anything else goes to the
  # "[REFUND REQUIRED]" email for a manual look.
  PAYPAL_LEGACY_PLAN = "PRO Monthly PayPal".freeze

  def process_paypal
    @provider = "PayPal"
    # item_name carries the key the user had when they subscribed. image_key
    # holds that value for every pre-existing user and never changes, so
    # renewals keep matching after the user resets their posting address.
    subscription_key = params[:item_name].gsub('Dabble Me PRO for ','') if params[:item_name].present?
    matched = User.find_by(image_key: subscription_key) if subscription_key.present?
    @user = matched if matched&.plan == PAYPAL_LEGACY_PLAN
    if @user.nil?
      explain_refund(
        if matched
          "#{matched.email} has this subscription key (#{subscription_key}) but is on the #{matched.plan} plan, not #{PAYPAL_LEGACY_PLAN}. " \
            "PayPal is closed to new subscribers, so only renewals of a legacy PayPal subscription are accepted."
        else
          "No account has the subscription key #{subscription_key.presence || '(none sent)'} from item_name \"#{params[:item_name]}\". " \
            "PayPal is closed to new subscribers."
        end,
        matched
      )
    end

    paid = params[:mc_gross]

    if @user.present? && @user.payments.size > 0 && @user.payments.last.date.to_date === Time.now.to_date
      # duplicate webhook, don't save, don't error
      { }
    elsif @user.present?
      Payment.create(user_id: @user.id, comments: "Paypal Monthly from #{params[:payer_email]}", date: Time.now.strftime("%Y-%m-%d").to_s, amount: paid )
      { }
    elsif params[:item_name].present? && params[:item_name].include?("Dabble Me")
      { error: "No eligible PayPal user" }
    end
  end

  # Why a notification wasn't recorded, and the closest account if one
  # matched, for the "[REFUND REQUIRED]" email.
  def explain_refund(reason, user = nil)
    @refund_reason = reason
    @refund_user = user
  end

  def gumroad_refusal(user, by_id, purchaser_id, email)
    if user.nil?
      "No account matches this purchase (Gumroad purchaser ID #{purchaser_id.presence || '(none sent)'}, email #{email.presence || '(none sent)'}). " \
        "It looks like a new subscriber, and Gumroad is closed to new subscribers."
    elsif user.plan == "Free" && user.gumroad_id.present?
      "#{user.email} matches by email but is on the Free plan, and their Gumroad purchaser ID on file (#{user.gumroad_id}) " \
        "differs from this one (#{purchaser_id.presence || 'none sent'}). Only renewals of an existing Gumroad subscription are accepted."
    elsif user.plan == "Free"
      "#{user.email} is on the Free plan and has never paid through Gumroad, so this is a new Gumroad purchase. " \
        "Gumroad is closed to new subscribers."
    else
      "#{user.email} (matched by #{user == by_id ? 'Gumroad purchaser ID' : 'email'}) is already on the #{user.plan} plan, " \
        "so this Gumroad charge would be a second payment."
    end
  end

  def payment_params
    params.require(:payment).permit(:amount, :date, :user_id,  :comments)
  end

  # Blank fields keep the user's current value. The new-payment form always
  # posts the ID fields empty, so applying blanks would wipe them. To clear an
  # ID on purpose, use the Rails console.
  def user_params
    params.permit(:plan, :gumroad_id, :payhere_id, :stripe_id).compact_blank
  end

  # The form's check_box posts payment[send_thanks] as "1" or "0". It is not
  # a Payment column, so payment_params leaves it out.
  def send_thanks?
    ActiveModel::Type::Boolean.new.cast(params.dig(:payment, :send_thanks)) == true
  end

  # The payment form names its user two ways: the User email field and the
  # User ID field. Returns [user, error]; user is nil when neither is filled in.
  #
  # The edit form prefills both with the payment's current user
  # (current_user_id), so when they disagree, the field still naming that
  # user is the one the admin left alone and the other one wins. On the new
  # form nothing is prefilled, so a disagreement is an error.
  def form_user(current_user_id = nil)
    email = params[:user_email].to_s.strip
    id = params.dig(:payment, :user_id).to_s.strip
    email_user = User.find_by(email: email.downcase) if email.present?
    id_user = User.find_by(id: id) if id.present?
    # An unchanged ID may name a deleted user; let the rest of the edit save.
    id_changed = id.present? && id != current_user_id.to_s

    return [nil, "No user has the email #{email}."] if email.present? && email_user.nil?
    return [nil, "No user has the ID #{id}."] if id_changed && id_user.nil?
    return [email_user || id_user, nil] if email_user.nil? || id_user.nil? || email_user == id_user
    return [email_user, nil] unless id_changed
    return [id_user, nil] if email_user.id == current_user_id

    [nil, "#{email} and User ID #{id} are different users. Clear one of the fields or make them match."]
  end

  def valid_payhere_signature?
    return true if Rails.env.test?

    secret = ENV["PAYHERE_SHARED_SECRET"].to_s
    signature = request.headers["HTTP_X_SIGNATURE"].to_s
    return false if secret.blank? || signature.blank?

    digest = OpenSSL::Digest.new("sha1")
    expected = OpenSSL::HMAC.hexdigest(digest, secret, request.raw_post)

    ActiveSupport::SecurityUtils.secure_compare(expected, signature)
  end
end
