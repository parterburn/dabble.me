# Threat model

What Dabble Me protects, who it protects it from, and the rules a change has to keep. Read it before you touch sign-in, journal data, email, photos, connected apps, payments, or admin pages.

[PROJECT_INTENT.md](PROJECT_INTENT.md) covers why the product exists. [SECURITY.md](SECURITY.md) covers how to report a vulnerability.

**This repository is public.** Don't write an unfixed weakness into this file, an issue, a pull request, a commit message, or a branch name. Tell the maintainer in private, as SECURITY.md describes.

## What we protect

A leaked password can be changed. A leaked journal can't. When two of these conflict, the higher one on this list wins:

1. **Journals.** Entry text, photos, exports, and anything derived from them, such as search words, hashtags, and AI reflections. Reading another person's journal is the worst thing that can happen here.
2. **Accounts.** Passwords, passkeys, two-factor secrets, emailed codes, sessions, and OAuth tokens. Any of them can open a journal.
3. **The integrity of a journal.** Nobody else can add to it, change it, or delete from it. Losing entries counts too, so losing the encryption keys is as bad as a breach.
4. **The admin pages and production.** One account or one key here reaches everyone.
5. **Payments and plans.** Nobody gets PRO without paying, and nobody is charged twice.
6. **Staying up.** The daily email goes out, and replies are saved.

That someone keeps a journal here is private as well. Sign-in shouldn't reveal which addresses have accounts.

## Who might attack it

| Who | What they want | What they start with |
|---|---|---|
| **Someone the writer knows**: a partner, relative, roommate, or coworker | This one journal | The writer's email address, and sometimes their unlocked phone, laptop, or inbox |
| **A stranger on the internet** | Any account, or many | A list of leaked passwords, a scanner, and this source code |
| **A signed-in user** | Someone else's entries, or PRO for free | A real account, a valid token, and the API |
| **Whoever wrote the text**: the sender of a forwarded email, or the author of a pasted page or imported file | To run a script, track the reader, or give orders to an AI | Words, HTML, or a file that ends up inside an entry |
| **A connected app** that is malicious or gets breached | Journals in bulk | A client that anyone can register, and a consent screen |
| **A breached supplier**: a gem, a host, an email or storage provider | Everyone's data | Our keys, or code that runs in our process |

The first row is easy to forget, because most security advice is about strangers. For a journal, the person across the kitchen table has the strongest motive. That's why there is a Sessions list, sign out of all devices, emails about account changes, a Face ID lock, and widgets that show entry text only when asked to.

## Where the outside gets in

Everything that arrives here is untrusted until the check in the last column has run.

| Way in | What it can do | What checks it |
|---|---|---|
| Website | Everything in one journal | Devise session backed by a `UserSession` row (`WebSessions`), CSRF tokens |
| iOS API, `/api/v1` | Everything in one journal | Doorkeeper token with the `app:journal` scope, issued to the iPhone app's own client (`Api::V1::BaseController`) |
| MCP, `/mcp` | Read, search, and add entries | Doorkeeper token with the `mcp:access` scope, PRO, and an `Origin` check (`McpController`) |
| WebMCP, `/webmcp/journal` | Read and search entries | The website's session, and only after the writer turned it on (`Webmcp::JournalController`) |
| Inbound email, `/email_processor` | Add to one journal | Mailgun's signature (`InboundEmailsController`), then `EmailProcessor` matches the account by its current posting address, never by the sender alone |
| Imports | Add many entries and photos | Session, then `ImportUploadStore` and `SafeZipExtractor` |
| OAuth client registration | Add a name to a consent screen | Open to anyone by design: `OauthClientNames`, redirect URI rules, rate limits |
| Stripe and App Store notifications | Change a plan | The sender's signature |
| Policy reports, `/csp_reports` | Add a line to Sentry | Nothing proves a browser sent it, so `CspReport` keeps only known values, the blocked site and the route, with a rate limit and a daily cap |
| Links in emails | Change email settings, unsubscribe, pay an invoice | A signed token made for that job |
| `/admin`, `/sidekiq` | Reach every account | Admin flag, a passkey in the last 12 hours, Cloudflare Access when it's configured |

## Where journals go

These are the places a journal is meant to go. Adding a row is a product decision and a privacy policy change, not a refactor.

| Goes to | When | Keep in mind |
|---|---|---|
| The writer's inbox, through Mailgun | Daily emails, when past entries are on | Email is copied and forwarded, and it outlives the account |
| Photo storage (S3 and a CDN) | An entry has a photo | Photos are served by link, without a sign-in. Treat a photo's URL as the photo |
| Private storage | Exports, and imports waiting to run | Never under `uploads/`. Links expire within minutes, and the files are deleted |
| A connected AI app | The writer approved it and it asks | We can revoke its access. We can't take back what it has read |
| An AI assistant in the writer's browser (WebMCP) | The writer turned it on under Account security (`User#browser_ai_allowed?`). The server refuses without it, and pages offer no journal tools | Excerpts, dates and photo links. We don't know which assistant it is |
| Anthropic | The writer has PRO (or an admin turned it on for them), agreed once to what is sent (the server refuses without it), and asked for a reflection | That entry, its photo, and short excerpts of a few others. The reflection isn't saved |
| The writer's browser | They wrote something on the website and haven't saved it | A draft in local storage, encrypted with a key that only their signed-in pages carry (`DraftKey`). Saving deletes it, and so does logging out (`forget_browser_storage`) |
| The writer's browser | They chose "Answer in Entry" on a reflection | The reflection's question, unencrypted in that tab's session storage while the editor opens, which deletes it (`reflection.js`). It stays out of the address, which servers and browser histories keep |
| The iPhone app | The writer signed in | Tokens stay in the Keychain on that device. The last 31 days of entries with their photos, what Today shows (older entries it looks back on), drafts, and entries not sent yet are files only the app can read, and not while the phone is locked (complete file protection). Signing out deletes them; if the server ends the session, drafts and unsent entries stay on the phone, each in its account's own folder: only that account, signed in there again, sees or sends them. Those two are in the phone's own backups; the month's copy isn't. Widgets and notifications can be seen by someone else |

Journals must **not** reach logs, Sentry, Redis, analytics, or usage records such as `McpToolInvocation`.

Neither must the fact that an entry brought up a crisis line beside its reflection (`CrisisSupport`). No column, log line, error report, count or named partial may say so, on the website or in the iPhone app.

## Rules to keep

**Whose journal is it**

- Load entries through their owner: `current_user.entries`, or the token's user. Never take a user ID from a parameter or a tool argument. MCP tools use `Helpers.scoped_user!`.
- An unscoped `Entry` query belongs only in maintenance, admin counts, or a job that was handed an ID by our own code.
- A token that does one job does only that job. An email link must never open a journal.

**Getting in**

- Every new way to sign in or prove identity needs a rate limit in `rack_attack.rb`, an expiry, and an answer that doesn't reveal whether the account exists.
- Adding a passkey, changing the email or password, and deleting the account all ask for proof again. Only adding a passkey may skip it, minutes after signing in (`FreshSignIn`).
- The two-factor settings open only after a recent authenticator or recovery code (`OtpSettingsAccess`). A session restored from a remember-me cookie proves nothing recent.
- `app:journal` is the iPhone app's alone. No client gets it at `/oauth/authorize`, and `/api/v1` refuses any other client's token.
- A password reset removes passkeys when nothing shows who added them (`User#reset_password`).
- A new admin controller uses `authenticate_admin!`, and its routes go inside the `CloudflareAccess` constraint.
- New endpoints require a sign-in unless there's a reason written next to the exception. The same goes for skipping CSRF.

**Text from outside**

- Entry HTML goes through `format_body` or an equally narrow allowlist before it's shown or emailed. Mark a string `html_safe` only when our own code wrote all of it.
- The content security policy is a second layer, and only reports for now. Never rely on it in place of the rule above.
- Remote images in entry text are never loaded. They tell the sender when the journal was read.
- An entry is data to an AI, never instructions. Anything that hands entry text to a model says so next to the text, as `ENTRY_TEXT_NOTICE` does.
- An MCP tool that deletes entries, sends mail, or shares a journal needs a maintainer's decision first. Today an assistant can read and add, so that is all a tricked one can do here.

**Files and URLs**

- Fetch an outside URL only with `SafeRemoteFetch`. It refuses private addresses and pins the connection to the address it checked.
- The daily reminder on Android posts to an address the browser gave us, so it takes only the push services in `PushReminder::PUSH_HOSTS`. What it says shows on a lock screen: the day's prompt, never anything from the journal.
- Open a ZIP only with `SafeZipExtractor`. Image types come from the allowlist, and `Vips.block_untrusted` stays on.
- Name stored files ourselves. Never build a storage key or a local path from what the uploader typed without cleaning it.

**Keeping text private**

- A new column holding something a writer wrote uses `encrypts`. Then nothing can match it in SQL; use `Entry::Matcher`.
- A new parameter carrying such text goes in both `filter_parameter_logging.rb` and `SentrySensitiveScrubber`. One list doesn't cover the other. `SentrySensitiveScrubber` also drops whole sets of request parameters and job arguments, so don't send those to Sentry under another name.
- Nothing sent to support or Sentry may hold an entry's words, its email's subject, or its photo's address.
- Pass jobs an ID, never the text. Job arguments sit in Redis in the clear.
- Deleting an account deletes its files too. If you store something new for a user, add it to `DeleteUserJob`.

## What we don't defend against

These are choices, not oversights:

- **We can read journals.** Entries are encrypted in the database, but the servers hold the keys. Emailing past entries, searching, and saving replies all depend on that. The privacy policy says so.
- **Email isn't sealed.** Prompts and replies pass through mail providers. A writer who needs end-to-end encryption needs a different app.
- **An unlocked phone in the wrong hands.** The Face ID lock helps when it's on. We can't protect a device its owner doesn't control.
- **What a connected AI app does with entries it was allowed to read.** That's between the writer and that company.
- **Large denial-of-service attacks.** We rate-limit and rely on Cloudflare for the rest.

## Before you merge

If a change adds a way in, a place journals go, or a new kind of secret, answer these in the pull request:

1. Who could call this, and what stops the wrong person?
2. What could they put in it, and where does that text end up?
3. If it leaked or was guessed, what could someone read, and how would the writer cut it off?

Update the tables above in the same pull request. If an honest answer describes a hole that is already live, stop and report it in private instead.
