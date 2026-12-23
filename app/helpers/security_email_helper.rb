# The "if this wasn't you" advice in security emails.
module SecurityEmailHelper
  # What to do on Account Security, after any step of the email's own ("remove the passkey").
  # An account with no password signs in by emailed code, so its inbox is what needs protecting.
  def secure_account_steps(user, *first_steps)
    steps = first_steps
    steps += ["change your password"] if user.has_password?
    steps += ["sign out of all other devices"]
    advice = "#{steps.to_sentence.upcase_first}."
    return advice if user.has_password?

    "#{advice} You sign in with codes we email you, so make sure nobody else can get into your inbox."
  end
end
