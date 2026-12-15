# frozen_string_literal: true

# Two weeks of PRO for a new account made on the web, with no card: the account starts on PLAN
# with an email every day, so the first two weeks show what Dabble Me is like at full speed.
#
# Web sign-ups only (RegistrationsController, EmailCodesController). Accounts made in the iOS
# app start on Free, since the app sells PRO with the App Store's own free trial (an
# introductory offer), and a PRO account has nothing to buy there.
#
# REMINDER_BEFORE the end, UserDowngradeExpiredWorker sends "Your PRO trial ends in 2 days"
# once (UserMailer.pro_trial_ending), and when it's over the same worker moves the account to
# Free like any lapsed plan: the email days drop to Sunday (User#restrict_free_frequency keeps
# the daily ones in previous_frequency, which a later upgrade puts back) and AI connectors are
# disconnected. Subscribing, or redeeming a gift, during the trial replaces it.
#
# Not paid PRO: User.paid_pro leaves trials out, so revenue and PRO counts don't include them.
module ProTrial
  PLAN = "PRO Trial"
  LENGTH = 14.days
  REMINDER_BEFORE = 2.days

  module_function

  # On a new web account, before its first save: the welcome email reads the plan.
  def start(user)
    return if user.persisted?

    user.plan = PLAN
    user.pro_trial_ends_at = LENGTH.from_now
    user.frequency = User::EMAIL_DAYS
  end

  def plan?(plan)
    plan.to_s.match?(/trial/i)
  end
end
