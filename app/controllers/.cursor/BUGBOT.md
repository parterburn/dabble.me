# Bugbot rules

Learned rules for parterburn/dabble.me that apply when a reviewed change is under `app/controllers/`.

## Auth: signing in cancels a scheduled account deletion

Applies to: `app/controllers/`, `config/initializers/`

DeleteUserJob destroys the account an hour after `deleted_at` is set, unless a sign-in clears it. Password sign-in runs a Warden strategy and sets event `:authentication`. `sign_in` (email-code sign-in, passkey sign-in, and the authenticator page after either) sets event `:set_user`. `Warden::Manager.after_authentication` is only the `:authentication` event, so those sign-ins leave `deleted_at` set and the job still deletes the journal. Session loads are event `:fetch` and must not clear a deletion: the person has not signed in again.

# BAD: `Warden::Manager.after_authentication { |user, _, _| user.cancel_pending_deletion! }`
# GOOD: `Warden::Manager.after_set_user except: :fetch { |user, _, _| user.cancel_pending_deletion! }`

Production bug, introduced in #367.

## Auth: an emailed confirmation code stands in for the password only when there is none

Applies to: `app/controllers/`

`EmailCode` purpose `"confirm"` proves the inbox for an account with no password (`has_password?` is false), and on the web `RegistrationsController#destroy` also accepts it (or a verified passkey) as a fallback when deleting an account with a password. Account Security, adding a passkey, and the API still require the password when the account has one: the web's `current_password_or_code_valid?` ignores `email_code` when `has_password?` is true, and the API has to make the same check before `EmailCode.confirm`, which consumes the code. A bearer token plus that code must not delete the account or register a passkey. A passkey added that way signs in later with no password and no authenticator code, including after the token is revoked. Accounts with a password confirm in the API with the password or with one of their passkeys.

# BAD: `EmailCode.confirm(current_user, params[:email_code])` whenever `email_code` is present
# GOOD: `params[:email_code].present? && !current_user.has_password? && EmailCode.confirm(current_user, params[:email_code])`

Introduced in #367.

## Entries: a Write save after the entry changed appends only what was added

Applies to: `app/controllers/`

Write on a day that already has an entry posts the whole editor, plus `entry[added]` when the browser can tell the new words from the ones that were there. If the entry gained words after the page opened, `kept_words_since_opened?` keeps those words and appends `entry[added]`. When the writer changed earlier words, the browser leaves `entry[added]` out. Falling back to the whole editor saves the words that were already there a second time, after the words that arrived in between.

# BAD: `added = params[:entry][:added] || params[:entry][:entry]`
# GOOD: when `opened_version` is stale and `entry[added]` is absent, don't save. Show the entry as it is now, then everything the writer sent, with the current `opened_version`, so the next save is of what they see
# BAD: sending `entry[added]` from a page that opened with unsaved words (`data-draft-unsaved`): it leaves those words out

Production bug, fixed in the review of #656.
