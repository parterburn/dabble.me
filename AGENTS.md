# AGENTS.md

## Cursor Cloud specific instructions

### Product overview

Dabble Me is a private journaling-over-email Rails 8.1 application. Users receive email prompts and reply to create journal entries. See `README.md` for full feature list.

### Threat model

Read `THREAT_MODEL.md` before changing sign-in, journal data, inbound email, photos, exports, connected apps, payments, or admin pages: what is protected, from whom, and the rules a change has to keep. Update its tables when a change adds a way in or a new place journal text goes. This repository is public, so report an unfixed weakness to the maintainer in private, never in a file, commit, branch name, or PR.

### Tech stack

- Ruby 4.0.10 and Node.js 22.x (managed via asdf), Rails 8.1, PostgreSQL, Redis, Sidekiq, Puma
- Sidekiq **8.1.x** on Rack **3.2.x** with connection_pool **3.x** (`Gemfile`). Sidekiq 8 needs Redis **7+** (Railway runs Redis 8). **sidekiq-cron** is **2.4.x** (current release line).
- Tests: RSpec with Capybara + headless Chrome

### Shell initialization

New shells must load asdf before running Ruby/Node commands:

```bash
. "$HOME/.asdf/asdf.sh"
```

Or ensure `~/.bashrc` sources it.

### Services required

| Service | For tests | For dev server |
|---------|-----------|----------------|
| PostgreSQL | Required | Required |
| Redis | Not needed (inline adapter) | Required (Sidekiq) |
| Sidekiq | Not needed | Required for async jobs |

### Starting services

```bash
sudo pg_ctlcluster 18 main start
redis-server --daemonize yes
```

`config/database.yml` sets no DB username, so the app connects to Postgres via peer auth as the OS user `ubuntu`. If a fresh cluster errors with `role "ubuntu" does not exist`, create it once:

```bash
sudo -u postgres psql -c "CREATE ROLE ubuntu WITH LOGIN SUPERUSER;"
```

Then create/seed the dev DB with the dev env vars: `bundle exec rails db:create db:schema:load db:seed`.

### Running the dev server

Development and test load a gitignored `.env` via `dotenv-rails` (see `.env.example`). A 1Password Environments mount at `.env` is the expected local source. Variables already set in the shell win over `.env`.

```bash
mkdir -p tmp/pids
MAIN_DOMAIN=localhost SECRET_KEY_BASE=dev_secret_key_base_1234567890 DEVISE_SECRET_KEY=dev_devise_secret_1234567890 bundle exec puma -p 3000 -C config/puma.rb
```

The seed admin account is `admin@dabble.ex` / `dabble` (created by `rake db:seed`).

### Running tests

Tests require several environment variables (see `.github/workflows/test.yml`):

```bash
MAIN_DOMAIN=test DEVISE_SECRET_KEY=test SMTP_DOMAIN=test AWS_ACCESS_KEY_ID=test AWS_BUCKET=test AWS_SECRET_ACCESS_KEY=test bundle exec rspec
```

Or simply `bundle exec rake` with the same env vars.

### Gotchas

- The `libheif1` .deb URL in `Aptfile` targets Debian and may have dependency conflicts on Ubuntu 24.04. Use the Ubuntu-packaged `libheif1` instead. The `libvips42t64` runtime package must be explicitly installed (the `-dev` package alone is insufficient).
- `tmp/pids/` directory must exist before starting Puma in cluster mode; create it with `mkdir -p tmp/pids`.
- RuboCop runs in CI and blocks PRs: `bundle exec rubocop` (`bundle exec rubocop -a path/to/new_file.rb` fixes most; avoid `-a` on whole old files, it rewrites every quote). Pre-existing offenses are grandfathered in `.rubocop_todo.yml`; don't add new entries to it, fix the code instead. New code uses double-quoted strings.
- `npm run build:css` builds marketing page Tailwind CSS to `public/marketing.css`. Run it after `npm install`.
- `npm run build:css:app` builds `public/app-tailwind.css` for logged-in pages restyled with Tailwind (`watch:css:app` while editing). The output is committed, and CI fails if it is stale, so rebuild and commit it after changing a restyled view or `app/frontend/stylesheets/app.tailwind.css`.
  - A page opts in with `<% content_for :tailwind, true %>` and a `<div class="tw …">` wrapper (see `devise/registrations/edit.html.erb`). Add the view to the `@source` list in `app.tailwind.css`; Tailwind scans nothing else.
  - Utilities are `!important` so they beat the legacy `ui.scss` styles. Don't reuse a Tailwind utility name (`flex`, `hidden`, `container`…) as a legacy class in the shared layout; `spec/lib/app_tailwind_css_spec.rb` checks the navbar and footer.
  - Shared pieces: `card`, `field-*`, `button-*` and `data-table` (in `app.tailwind.css`); `paginate records, theme: "tw"` (`app/views/kaminari/tw/`); and for admin pages, `admin/_header` (title and section tabs) and `admin/_section` (a titled card around a table).

### Sidekiq-Cron

Schedule file: `config/sidekiq_cron_schedule.yml`. With `SIDEKIQ_CRON_ENABLED` set, `config/initializers/sidekiq.rb` follows the [sidekiq-cron](https://github.com/sidekiq-cron/sidekiq-cron) pattern: `require "sidekiq/cron"` + `Sidekiq::Cron.configure { ... }`. The gem’s **ScheduleLoader** loads that YAML when each **Sidekiq** process starts.

| Variable | Purpose |
|----------|---------|
| `SIDEKIQ_CRON_ENABLED` | Set on worker environments so Sidekiq registers cron + loads the schedule at boot. Omit locally unless you want cron in dev. |

If Redis loses cron keys while Sidekiq stays up, reload from disk without restarting Sidekiq: **`bundle exec rake sidekiq_cron:reload`** (same semantics as boot: `load_from_hash!` / `load_from_array!` with `source: "schedule"`). On **Railway**, add a **Cron** service every 15 minutes with that command (same env vars / Redis URL as the web app). The rake task retries transient Redis connect timeouts (common on private-network cold starts).

### Encryption at rest

Journal text and account secrets are encrypted with Active Record Encryption: `entries.body`, `original_email_body` and `original_email`; `users.user_key` and `image_key` (deterministic, so exact lookups work), `first_name`, `last_name`, `past_filter`, `otp_auth_secret` and `otp_recovery_secret`; `hashtags.tag`; `exports.search_term`; `push_reminders.endpoint`, `p256dh_key` and `auth_key`.

- Never read these columns in SQL (`LIKE`, regex, `ORDER BY`, `= ''`). Match entry text with `Entry::Matcher`; compare and sort the others in Ruby. `pluck` decrypts.
- Development and test use fixed, insecure fallback keys, so no setup is needed. Production needs the three key variables; `EncryptionCheck.verify!` stops a web or worker process that lacks them or holds different keys from the process that started first.
- In specs, `stored_value(record, column)` and `ciphertext?` (`spec/support/encryption_helpers.rb`) read what the database actually holds.

| Variable | Purpose |
|----------|---------|
| `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `_DETERMINISTIC_KEY`, `_KEY_DERIVATION_SALT` | The keys. Losing them loses every encrypted row; so does changing them any other way than below. |
| `ACTIVE_RECORD_ENCRYPTION_SECOND_PRIMARY_KEY`, `_SECOND_DETERMINISTIC_KEY`, `_SECOND_KEY_DERIVATION_SALT` | Only while replacing the keys. The app also reads what these wrote, and never writes with them. All three or none. |

A plaintext value in an encrypted column raises. There is no setting or task that reads or writes one.

#### Replacing the encryption keys

The site stays up throughout. Finish each step on every service (web, worker, cron) before the next one: a server on step 1 can read what a server on step 2 writes, but a server from before step 1 can't.

1. **Add the new keys as the second set** and deploy. Everything is still written with the old ones.
2. **Exchange the two sets**, in one change, and deploy. New writing uses the new keys, and both are read. `rake encryption:status` prints a short code for each key, which must match on web and worker.
3. **Re-encrypt**: `rake encryption:reencrypt` starts `EncryptionKeySwapWorker`, which goes through every encrypted model in batches (`EncryptionKeySwap`). It can be started again at any time. `rake encryption:status` counts what each set still holds.
4. **Finish**: `rake encryption:finish` reads everything again and refuses if anything still needs the old keys. Then it moves the `EncryptionCheck` row.
5. **Remove the second set** and deploy. If step 4 was skipped, `EncryptionCheck` won't let the server start.

Until step 5, exchanging the two sets again goes back (then run steps 3 and 4 the other way). Keep the old keys for as long as any database backup from before step 4 exists.

A new deterministic column needs `deterministic: { fixed: false }`; with plain `true`, Rails keeps writing it with the old keys. A new encrypted model is picked up by itself.

### Admin access

Admin pages (`/admin/*` and `/sidekiq`) have two extra gates on top of `users.admin`. Doorkeeper's own client screens (`/oauth/applications`) are switched off; `/admin/oauth` lists OAuth clients instead, and `OauthAppCleanupWorker` deletes self-registered ones unused for 30 days. Connected apps lose access after 30 days unused, the iOS app after a year (`OauthIdleExpiry`: refused at `/oauth/token`, revoked nightly by `OauthIdleTokenWorker`). Token rows are revoked, never deleted, so `ConnectedAppUsage` can show "Last used".

- **Passkey every 12 hours.** These pages open only after the session confirms a passkey (`AdminAccess`, checked by `ApplicationController#authenticate_admin!` through `require_admin_passkey`, and by `AdminPasskeyGate` around Sidekiq), whichever way the admin signed in. The rest of the site doesn't ask, except to add another passkey: without that, a session with only a password or an emailed code could add its own and get in. A new admin controller must use `authenticate_admin!`. Passkey sign-in counts; a password, a 2FA code or a remember-me cookie alone sends an admin page to `/passkeys/verification/new`. An admin without a passkey is sent to add one, on the web and with their password (not an emailed code, not the minutes after a code sign-in). A locked-out admin is recovered from the Rails console.
- **Passkeys stay.** Nothing in the app removes an admin's passkey (`AdminAccounts`; `WebauthnCredential` refuses `destroy`), and an admin's account can't be deleted from the web, the API or `DeleteUserJob`. An emailed-code sign-in never treats an admin as unclaimed, so it wipes nothing and still asks for 2FA. The app's API won't add a passkey for an admin at all, and another admin can't change an admin's email from `/admin`. In the console: `AdminAccounts.allow_passkey_removal { credential.destroy! }`. Never remove passkeys with `delete`/`delete_all`, which skip the guard.
- **No password.** `bin/rails "admin:remove_password[email]"` clears an admin's password (it refuses one with no passkey), leaving a passkey or an emailed code (plus 2FA, if on). An account with no password confirms the 2FA settings' re-check with an emailed code while 2FA is off (`OtpSettingsRefresh`).
- **Cloudflare Access.** With both variables set, those routes also need a valid Cloudflare Access token (`CloudflareAccess` checks the `Cf-Access-Jwt-Assertion` header against the team's signing keys); anything else gets a 404. Without them the check is off, as in development and test.

| Variable | Purpose |
|----------|---------|
| `CLOUDFLARE_ACCESS_TEAM_DOMAIN` | e.g. `dabble.cloudflareaccess.com` |
| `CLOUDFLARE_ACCESS_AUD` | The Access application's Application Audience (AUD) tag |

### Sign-in by emailed code

Log in and Sign up ask only for an email (web: `EmailCodesController`; app: `Api::V1::EmailCodesController`; both through `EmailSignIn`). The email field also offers saved passkeys. Continue always emails a six-digit code and shows the code page, with or without an account at that address, so nothing on screen says which emails have accounts. An unknown address gets an account only once its code is entered, and the code also confirms the address (`users.email_verified_at`). The code page has "Use password instead" (Devise's own sign-in; `CodeAwareFailureApp` sends a failure back to the code page), and an account with 2FA always needs its authenticator code after the emailed one. An account that hasn't proven its address (`EmailSignIn.unproven?`) confirms it with an emailed code before it can turn 2FA on (`SessionsController#validate_otp`).
- The 2FA settings open for 15 minutes after an authenticator or recovery code entered in that browser, or, while 2FA is off, after a sign-in or a re-check (`OtpSettingsAccess`). devise-otp's own check is replaced, and so are its `edit`, `update` and `reset` (`OtpTokenSettings`). Recovery codes show only for 10 minutes after 2FA is turned on, and turning it off emails the owner.

- A new account starts on its owner's time zone (`SignUpTimeZone`): the code page sends the browser's, and an account made in the app takes the phone's from its first signed-in call (`X-Time-Zone`), since the app's sign-up requests don't send it. Any new way to make an account should set it too.
- `EmailCode` holds keyed digests only, never the code or the address. Codes last 10 minutes and work once; the three newest stay live so a resend doesn't break the one before. Limits: 5 wrong guesses per code, 20 per address per day, 5 sends per address per hour, one per 30 seconds, plus Rack::Attack per IP. `EmailCodeCleanupWorker` deletes rows after two days.
- An account made this way has no password (`User#has_password?`). Wherever the password is asked for (Account Security, the delete page, adding a passkey, the app's Delete Account and Add a Passkey) it gets "Email me a code" instead: an `EmailCode` with purpose `confirm`, tied to the account. On the web delete-account page (`/settings/delete-account`), accounts *with* a password can also confirm deletion with a passkey or an emailed `confirm` code. Setting a password later works as usual, and so does Forgot password.
- A password reset proves the inbox too (`User#reset_password`). On an unclaimed account (`EmailSignIn.unclaimed?`) it clears what a first code sign-in would, keeping the new password. On an account from before `EmailSignIn::UNCLAIMED_FROM` it removes the passkeys. Newer accounts with a proven address, admins, and accounts with 2FA keep theirs.
- The emailed code is the only way to make an account, on the web and in the app: there is no sign-up by password. Accounts with a password keep it. Nothing forces anyone off passwords.

### Where sign-ups come from

`SignUpSource` records it for web sign-ups, on our own server with no script. A signed-out visitor's first page sets an encrypted first-party cookie (30 days) with the source (`?ref=`, else `utm_source`, else the referring site), the `utm_campaign` and the landing page's route; the new account takes them as `users.referrer`, `signup_campaign` and `signup_landing_page`. The first named source wins, and `direct` means the browser named none. Admin Stats groups accounts by `SignUpSource::CHANNEL_SQL`.

- Tag links you post with `?ref=name` (`https://dabble.me/?ref=producthunt`); a new name needs no code. Add a site's hosts to `SignUpSource::NAMES` when it shows up under several.
- Any new way to make an account on the web should call `SignUpSource.set`. App sign-ups have no source, because the App Store doesn't pass one on.
- Never store the full referring address or our own full path: they can hold search words and tokens. The privacy policy describes what is kept, so change it along with this.

### Photo links

Build every link to an entry's photo with `Entry#image_url_cdn` or `display_image_url`, never from `entry.image.url`. With both variables set, `PhotoLink` signs the address (a CloudFront signed URL) so it expires; without them, as in development and test, links are plain.

- `expires:` says who the link is for: `:app` (default; web and iOS), `:email`, or `:ai` (MCP, an hour). `:app` and `:email` links change once a calendar month, not daily, because Cloudflare counts each new source address it resizes and caps the count.
- Never store a photo link. A cached fragment that holds one needs `PhotoLink.cache_stamp` in its key.
- Don't cache a fragment that holds an entry's words. The cache is in Redis, which journals must not reach (`THREAT_MODEL.md`).

| Variable | Purpose |
|----------|---------|
| `PHOTO_LINK_KEY_ID` | ID of the CloudFront public key (`K…`) |
| `PHOTO_LINK_PRIVATE_KEY` | Its RSA private key: a PEM, or that PEM as one line of Base64 |

### Crisis line in Reflection

When an entry suggests its writer may be thinking about suicide or hurting themselves, a card with a crisis line goes over its Reflection, on the web (`CrisisSupport`, `CrisisSupportHelper`) and in the iPhone app (`CrisisSupport.swift`, which also checks replies in the chat). `config/crisis_support.json` holds the phrases and the numbers for both; the app is built with it, so a change there reaches iPhones only with a new version.

- On the web, Claude can bring the card up too, by starting its reflection with `Entry::AiAssistant::SUPPORT_MARK`. The card comes even when the reflection fails or the month's are used up.
- Check a number on its service's own site before changing it, and update `checked`. The country comes from the browser's time zone, then the account's; on iPhone, from the device's region. Anywhere we list no line, the card links to a directory of every country's.
- Add a made-up entry to `spec/fixtures/crisis_examples.json` with each new phrase: one that should show the card and one ordinary day that shouldn't. Both test suites read it.
- Nothing may record that the card was shown (`THREAT_MODEL.md`), so don't render it from a partial: Rails and the monitoring tools note those by name.

### Content security policy

`config/initializers/content_security_policy.rb` says what a page may load. It is **report-only**: browsers block nothing and post what they would have blocked to `/csp_reports`, which passes it to Sentry as "Content security policy: …" (`CspReport`).

- An inline `<script>` needs `nonce="<%= content_security_policy_nonce %>"`. Don't use `onclick=""` or other `on…` attributes; add the listener from a script. `spec/requests/content_security_policy_spec.rb` checks the views.
- A page that loads from a new site needs that site in the policy: for every page in the initializer, or for one with `content_security_policy(only: …)` in its controller (`AdminController`).
- `CspReport` keeps only the route, the blocked site, and the script's name and line, because the report itself holds full addresses. It sends each problem 3 times a day at most, and 50 in all, since anyone can post one. It drops inline scripts that name no file: extensions and link scanners add those, and browsers name the page for ours.
- To start blocking, set `content_security_policy_report_only` to false once Sentry has had none of ours for a couple of weeks. A day tagged `csp_daily_limit_reached` proves nothing, because later reports were dropped.

### Exports

The Export page is `/entries/export` (`ExportsController#new`, linked under Settings); with `.md` it streams the journal as Markdown on the spot (`ExportMarkdown`). Its form posts back to the same path (`#create`): `download=markdown` streams the Markdown, anything else starts an `Export`, for everything or for one year or search. `ExportEntriesJob` builds a ZIP with `ExportArchive` (`journal.html` from `ExportHtml`, `journal.md`, `entries.json`, `images/`), `ExportStore` uploads it privately, and `UserMailer.export_ready` emails a link. Asking for the same thing again within `Export::LIMIT_PERIOD` (12 hours) downloads the last export; `exports.scope` says what an export holds (`all`, `year:2021`, or `search:` with a keyed digest). The search words are kept in `exports.search_term`, encrypted, only to name the file and title its documents. A person can start `Export::HOURLY_LIMIT` (10) exports an hour.

- The emailed link goes to `ExportsController`, which needs a sign-in and only shows an export to its owner. `download` redirects to a storage link that lasts `Export::LINK_LIFETIME`. Never attach an export to an email or link to its file directly.
- Exports are private: stored under `exports/` with no public ACL, in `AWS_EXPORTS_BUCKET` when set (`AWS_EXPORTS_REGION` if its region differs). Don't write them under `uploads/`, which is served publicly.
- They last `Export::LIFETIME` (7 days). `ExportCleanupWorker` (daily, in `config/sidekiq_cron_schedule.yml`) deletes expired files; a storage lifecycle rule on `exports/` should back it up.

### Imports

`/entries/import` takes Day One, Apple Journal, Diarium and 750 Words exports, plus formats any app can produce: plain text, JSON, and a ZIP of dated photos. Closed services (OhLife, Ahhlife, Trailmix) have no importer of their own; `ImportController::RETIRED_TYPES` sends their old links to the matching format, and their `Inspiration` categories stay because old entries carry them. The web server and the Sidekiq worker are separate machines with no shared disk, so never pass a job a local path: `ImportUploadStore.store!` puts the file in the private exports storage (under `exports/imports/`) and returns a key, and the job reads it with `ImportUploadStore.open(key) { |path| … }`, which deletes it afterwards. Importers inherit from `JournalImporter` and their jobs from `ImportUploadJob`. A pasted journal is posted as `entry`, which logs and Sentry filter; don't post journal text under a parameter they don't. Cloudflare refuses requests over 100 MB, so bigger exports can't be uploaded.

### Newsletters

Letters to subscribers live in `newsletters/<name>/`: one Markdown `letter.md`, and a `newsletter.yml` naming its variants and who gets which (`newsletters/README.md` has the format). `Newsletter` (`app/lib/newsletter.rb`) loads them, `NewsletterMailer` sends one, and `NewsletterDeliveryJob` sends a person a newsletter at most once, recorded in `newsletter_deliveries`.

- `newsletter.yml` lists the audiences, `pro`, `free` or both. Everyone needs `users.send_updates` true ("Send me updates about Dabble Me" in email settings); journal prompts (`frequency`) are a separate setting. Free accounts must also have no bounces and, with `active_within_months`, a recent sign-in or entry. An audience can send from its own address and Mailgun domain.
- `rake 'newsletter:preview[name,email]'` emails every variant to one account. `rake 'newsletter:send[name]'` prints who would get what and sends only with `SEND=yes`; `PLAN=` limits it to one plan and `LIMIT=` to a number of emails. A send is refused while a letter contains `TODO` or `MAILING_ADDRESS` is unset.
- A letter's `{{gift_url}}` and `{{gift_name}}` come from the `Gift` named by `NEWSLETTER_GIFT_CODE`. This repository is public, so never commit a gift code. The send is refused unless that code is listed in `GIFT_CODES`, capped and not used up.
- The unsubscribe link (`/updates/unsubscribe`, `EmailUpdatesController`) takes the same signed token as the settings links and accepts a one-click POST without CSRF.

### Service notices

`/admin/notices` (`AdminController#notices`) sends the one email that goes to everyone with a journal: a reminder to export it, under an optional message the admin types. It is for a shutdown, a change of operator, or anything else every writer has to hear about, so it ignores `send_updates` and `frequency`.

- It is narrow on purpose, because it reaches every writer from the real domain. `ServiceNoticeMailer` fixes the subject and body. The admin's message is plain text, at most `ServiceNotice::MESSAGE_LIMIT` characters, with no links. The audience is always `ServiceNotice.recipients`: accounts with an entry that aren't being deleted and haven't stopped notices. One goes out per `ServiceNotice::COOLDOWN` (24 hours): `send_to_everyone!` checks that under a lock, and a unique `sent_on` backs it up. Don't add a subject field, HTML, links, audience filters or a second template unless asked.
- "Send me a preview" emails the admin alone. Sending to everyone needs the recipient count typed back. If the emails can't be queued, the notice is not recorded (`ServiceNotice::NotQueued`), so it can be sent again straight away.
- `ServiceNoticeJob` queues `ServiceNotice::BATCH_SIZE` people at a time with one call to the queue, then hands on to a copy of itself, so a retry repeats one batch at most. Each `ServiceNoticeDeliveryJob` goes out at `ServiceNotice::PER_MINUTE`; `service_notice_deliveries` keeps a retried job from emailing anyone twice, and the page shows how many of each notice have gone out.
- Each person's copy links to `/notices/stop` (`NoticeStopsController`, also its one-click `List-Unsubscribe`), signed with that delivery's token. Stopping skips them for `ServiceNoticeDelivery::STOP_PERIOD` (a year), which covers a shutdown's reminders without silencing an unrelated notice years later.

### Closing the service

`/admin/closing` (`AdminController#closing`) is the switch for shutting Dabble Me down. An admin picks the last day and types `CLOSE`; that writes the one `SiteClosure` row. The date can be moved, and "Call off the closing" deletes the row and puts everything back.

- `closes_on` is the last day the service works. `SiteClosure#closed?` turns true when that day ends in `SiteClosure::TIME_ZONE` (Pacific), not at midnight UTC, so nobody in the US loses the service before the date they were told. Use `SiteClosure.today`, not `Date.current`, when comparing against it.
- **From the announcement:** `refuse_when_closing` sends sign-up (`RegistrationsController#new`/`#create`), `PaymentsController#checkout` and `/subscribe` to `/goodbye`, and the `/pay` redirects in `config/routes.rb` do the same. Both layouts show a banner with the last day (`shared/_closing_banner`, `shared/_marketing_closing_banner`), and the marketing navbar's "Get started" becomes "Export your journal".
- **Once the last day has ended:** `ApplicationController#show_goodbye_when_closed` redirects the marketing pages and the journal (`PAGES_CLOSED_WITH_THE_SITE`) to `/goodbye`, and `SendHourlyEntriesWorker` sends nothing. Sign-in, exports, account settings, `/privacy`, `/terms` and the admin pages keep working, and admins still see the journal. The API, MCP and inbound email are left alone.
- The banner reads `site_closure` (memoized on the controller). The admin form uses its own unsaved `SiteClosure`, never that record, and the error pages skip the lookup so they render with the database down.
- It emails nobody (send a service notice), cancels no Stripe subscriptions and deletes no data. The pages tell people journals are deleted `SiteClosure::DELETION_DELAY` (30 days) after the last day; that is done by hand.

### Failed renewals

`FailedPayment` (`app/lib/failed_payment.rb`) covers a Stripe PRO renewal that couldn't be charged. Stripe tries `FailedPayment::TRIES` (5) times over about three weeks, then cancels. That schedule is a Stripe setting (Billing > Revenue recovery > Retries): change both together, because the last-try email is sent on the second-to-last failure.

- `invoice.payment_failed` stores the failure on the user (`payment_failed_*`, `payment_last_try_at`) and sends `UserMailer.payment_failed` at the first failure and before the last try, once each per invoice. `invoice.payment_succeeded` and `customer.subscription.deleted` clear it.
- While `User#payment_failed?`, the site (`shared/_failed_payment_banner`), the daily email and `/api/v1/me` (`failed_payment`) show a notice, and `UserDowngradeExpiredWorker` leaves PRO on.
- When Stripe gives up, the account goes Free and gets `UserMailer.payment_failed_downgrade`.
- Every link goes to `/billing/pay` (`FailedPaymentsController`): a signed token, no login, straight to Stripe's page for that invoice. Once it's paid or cancelled, it shows a page instead; paying the invoice of a cancelled subscription would not restart it.

### Refunds and disputes

Refund in full, or lose a dispute, in Stripe and `StripeSubscriptionReturns` (`app/lib/stripe_subscription_returns.rb`) settles a monthly or yearly plan. The `Payment` drops to $0 and is marked "(refunded or disputed)", the subscription is cancelled at once and the account goes Free.

- A refund ends nothing if a later payment was kept. To give a payment back and keep the subscription going, make it a partial refund.
- A lost dispute always cancels the subscription. PRO stays only while another kept payment still covers it. No email goes out.
- An open or won dispute changes nothing. Lifetime has its own rules (`StripeLifetime::Returns`).

### Daily reminder on Android

Settings on an Android phone has a "Daily reminder" card (`registrations/_daily_reminder`, `daily_reminder.js`): a web push notification with the day's prompt, at an hour the writer picks in their account's time zone. iPhones aren't offered it; the app schedules its own. `SendPushRemindersWorker` runs hourly and skips anyone who has written that day.

- `PushReminder` holds one row per browser, tied to its `UserSession` and deleted with it (a database cascade), so signing a phone out by any route ends its reminder. A browser that hasn't been opened for `Devise.remember_for` loses its session row, and so its reminder.
- The browser's push address is encrypted, and only the hosts in `PUSH_HOSTS` are accepted, because our server posts to it.
- Never put journal text in the notification: it shows on a lock screen.
- `public/sw.js` only shows the notification and opens its link. It has no `fetch` handler, so it can't affect how pages load.
- Changing the keys ends every reminder that's on, but its rows stay and Settings still says "On": run `PushReminder.delete_all` in the console afterwards. Set both on the web and worker services; without them the card isn't shown and nothing is sent.

| Variable | Purpose |
|----------|---------|
| `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` | Sign the notifications. Make a pair with `bin/rails push_reminders:keys` |

### iOS app

SwiftUI app in `ios/` (see `ios/README.md`). Generate the project with `cd ios && xcodegen generate`; `DabbleMe.xcodeproj` is gitignored. There is no Swift toolchain on Linux, so a cloud agent can't build it: Xcode Cloud does, on every pull request that touches `ios/`. Its check, `DabbleMe | Pull Request | Test - iOS`, compiles the app and runs the unit tests; don't merge an iOS change until it's green, because a merge to `main` goes straight to a TestFlight build. Xcode Cloud's compute hours are limited per month and TestFlight builds share them, so batch iOS commits into one push. When the change shows on screen, start the **iOS screenshots** workflow on the branch (`gh api -X POST repos/parterburn/dabble.me/actions/workflows/ios.yml/dispatches -f ref=<branch>`) and look at the main screens, light and dark: `bin/ios-screens <pr number>` saves them as `light.jpg` and `dark.jpg` (it reads the job's log, because cloud sessions can't download artifacts). It never blocks a merge. With each iOS change, rewrite `ios/TestFlight/WhatToTest.en-US.txt` (the build's "What to Test" notes). Don't bump `CURRENT_PROJECT_VERSION` in `ios/project.yml`, and don't name a build number in the notes: Xcode Cloud replaces the build number with its own counter when it archives, so the repo's number never reaches TestFlight (open the notes with what changed instead). Rewrite the notes for the build; don't add to the last build's: TestFlight cuts them off at 4,000 characters (`WhatToTestNotesTests` checks the length). It talks to `/api/v1` (`app/controllers/api/v1/`) with Doorkeeper tokens from the first-party `MobileApp` client, which `db:migrate` / `db:seed` register. The API specs are in `spec/requests/api_v1_spec.rb`.
