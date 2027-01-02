# Dabble Me — Project Intent

> A note for any agent (human or AI) reading this code: this document captures the *why* behind the codebase. The README explains what it does and how to set it up; this doc explains the underlying intent so you can make changes that stay aligned with the original goals.

---

## 1. Core idea

**Dabble Me is a private journal that lives in your email inbox.**

The defining bet is that *people will journal more often if they don't have to remember to open another app*. Email is the lowest-friction surface that almost every adult on the internet already checks daily. So the product:

1. Sends you a "How was your day?" email on a schedule **you** pick (specific weekdays + a specific hour, in your local time zone).
2. Lets you simply **reply to that email** — and the reply body becomes your journal entry, complete with image attachments.
3. Surfaces a **random past entry** at the bottom of every prompt email, so each new entry is also a chance to re-encounter your own history.

Everything else in the codebase is in service of those three loops.

## 2. Original motivating context

Dabble Me was built as a **direct replacement for OhLife** — a much-loved email-based journaling service that shut down. The product still treats this as a load-bearing audience:

- OhLife exports import as plain text, with their photo archive as a ZIP of dated photos ([entries/import](app/controllers/import_controller.rb)). The old `/entries/import/ohlife` link leads there.
- There's an SEO landing page at `/ohlife-alternative` ([welcome_controller.rb](app/controllers/welcome_controller.rb)).
- There's a Day One migration page at `/day-one-alternative` (import + email journaling), kept separate from the MCP comparison at `/dabble-me-vs-day-one-ai-journaling`.
- Imported entries are tagged with their source in `Inspiration.category` ("Day One", "Plain text"…) so they're identifiable forever. Entries brought in by the retired importers keep `Inspiration.category = "OhLife"` (and similarly Ahhlife / Trailmix); a new OhLife import is tagged "Plain text".

If you're modifying behavior around imports, scheduling, or the email reply format, **do not break OhLife parity unless explicitly asked** — that audience is part of the product's reason for existing.

## 3. Product surface area (and what each piece is for)

| Surface | Purpose / intent |
|---|---|
| **Hourly cron + per-user schedule** ([SendHourlyEntriesWorker](app/workers/send_hourly_entries_worker.rb)) | The single most important job in the system. If this misses a run, users don't get their journal prompt. It's the *only* job wired up to Sentry cron monitoring (the Sentry plan only allows one monitor — that's the one). |
| **Email reply ingestion** (Mailgun → `email_processor` → Griddler) | The primary way entries are created. Reply-to-post must keep working; web compose is secondary. |
| **Web app** (`/entries`, `/write`, `/search`, `/rewind/:year`) | For browsing, searching, and the more involved features (Rewind, calendar, songs view). Treat the web UI as a companion to email, not the primary surface. |
| **AI reflection** ([Entry::AiAssistant](app/models/concerns/entry/ai_assistant.rb), `EntriesController#reflection`) | **PRO** on the web, up to `AiUsage::MONTHLY_LIMIT_USD` of AI cost per account a month (`User#can_ai?`). A checkbox on the admin user page turns it off for a PRO account (`ai_opt_out`) or on for a Free one (`ai_opt_in`). The writer agrees once before anything is sent. "Reflect on Entry" in an entry's menu asks Claude for one reflection and shows it in a modal; nothing is saved. Free accounts don't see it. On the web, conversations, sentiment, and patterns across entries are deliberately left to the MCP connector: don't bring back stored AI replies, reply-to-AI email, or auto-tagging unless asked. The iOS app writes its own reflections on-device for every plan, with a follow-up chat that isn't saved. |
| **Hashtag support** | User-driven tagging for entries they want to find later. |
| **Spotify songs** | Entries can carry a list of songs; the UI embeds Spotify players. Adds a "what was I listening to" dimension to memory. |
| **Image upload (S3 + CloudFront + libvips/libheif)** | One stored image per entry; up to 8 photos are combined into a single collage. HEIC/HEIF is explicitly supported because that's what iPhones produce by default. Conversion happens async via [ProcessEntryImageJob](app/jobs/process_entry_image_job.rb) (or [ImageCollageJob](app/jobs/image_collage_job.rb) for several photos) with a placeholder image while it works. |
| **MCP server** (`/mcp`, [McpController](app/controllers/mcp_controller.rb), [Mcp::DabbleServer](app/lib/mcp/)) | Lets PRO users connect Dabble Me to AI clients (Claude, etc.) over OAuth so the assistant can search/list/analyze/create entries. **Listed in the Claude and ChatGPT plugin directories** ([docs/plugins.md](docs/plugins.md)), so non-technical users can one-click install. Decisions about MCP UX, naming, scope descriptions, and OAuth flow should be made with that audience in mind, not just power users. |
| **iOS app** ([ios/](ios/README.md), `/api/v1`, [MobileApp](app/lib/mobile_app.rb)) | Native SwiftUI companion for reading back through the years and writing on the go. Signs in natively, with an emailed code, password or passkey, and gets an OAuth token (`app:journal` scope); the web consent screen refuses its client. Open to free and PRO; free accounts write text entries there (photos, links, editing and search are PRO). Like the web UI, it's a companion to email, not a replacement. In-app editing works on a structured copy of the body ([Api::EntryDocument](app/lib/api/entry_document.rb)) covering the web editor's formatting; entries with anything else open as a simplified copy, with a warning before saving that some formatting may be lost, so the app never flattens stored HTML silently. |
| **Admin portal** (`/admin/*`, Sidekiq UI at `/sidekiq`) | Operator-only views: user counts, payments/MRR, OAuth apps, service notices, Sidekiq state. Gated by `User#admin?` plus a passkey check every 12 hours ([AdminAccess](app/lib/admin_access.rb)), and Cloudflare Access when it's configured. |
| **Rewind (year in review)** (`/rewind/:year`; `/review/:year` redirects there) | Always-on, surfaced under Journal as Stats. Pushed harder in marketing/email around end-of-year and start-of-year. The intent is "annual reflection ritual" — the EOY/BOY push is a campaign on top of an evergreen feature. |

## 4. Business model & plan tiers

- **Free** users get journaling with restricted email frequency.
- **PRO** users (Monthly/Yearly/Lifetime through Stripe or the App Store, plus legacy Forever via PayPal/Gumroad/Payhere) get the full feature set, including:
  - Unlimited daily emails
  - **MCP access** (PRO-only — see `Oauth::*` controllers and the `/security` page). There is deliberately no passkey/2FA gate: anyone who can approve the OAuth consent screen is already signed in and can read the journal on the web, so the gate added friction without protection. Users get an `oauth_app_connected` email for each newly connected app instead (the defense against consent phishing).
  - AI reflections on the web
- Downgrades are real: [`User#revoke_doorkeeper_oauth_if_downgraded_from_pro`](app/models/user.rb) revokes MCP access when someone leaves PRO, and [UserDowngradeExpiredWorker](app/workers/user_downgrade_expired_worker.rb) handles plan expiry daily ([AppleSubscriptionRefreshWorker](app/workers/apple_subscription_refresh_worker.rb) for App Store plans).

Stripe is the primary path; PayPal/Gumroad/Payhere are kept for **historical** users who paid years ago and should not lose access. Don't remove that legacy code unless those users have been migrated.

## 5. Implicit design principles I've inferred

These aren't written down anywhere but the code clearly reflects them.

1. **Email is the contract.** The schedule, the reply-to-post format, and the prompt subject line are user-visible surfaces. Changes here ripple to every user's inbox — treat them with the same care as a public API.
2. **Privacy first.** It's a *private* journal. There is no social graph, no sharing, no public entries. Don't add features that weaken that posture.
3. **Resilience over throughput.** [SendHourlyEntriesWorker](app/workers/send_hourly_entries_worker.rb) explicitly swallows per-user errors so one bad user doesn't break everyone else's prompt. The "uploading image" placeholder has a 30-minute timeout so a crashed worker can't permanently break an entry's UI. The system is biased toward "keep working for the other users" over "fail loudly."
4. **Solo-operator friendly.** One Sentry cron monitor (matches the plan limit). Sidekiq-Cron instead of an external scheduler. Free-tier-friendly third-party services listed in the README. The architecture assumes a single maintainer on a small budget.
5. **Years of data matter.** The earliest migration is from 2014. Users have over a decade of entries. Migrations and model changes need to assume that history is precious and irreplaceable.
6. **Don't over-modernize.** Major versions (Ruby, Rails, Rack, Sidekiq, Devise) move one step at a time, each in its own PR, after the previous one has run cleanly in production. Don't bump major versions casually.

## 6. Things that look weird but are intentional

- **The bad-request guard middleware is installed three times** ([config/application.rb](config/application.rb)): once before `Rack::MethodOverride`, which parses POST bodies ahead of Rails' error handling, once around Rack::Attack, and once innermost, reading the parameters itself. All three are needed to turn malformed-request errors into 400s.
- **Hourly worker's cron schedule is duplicated** in both [config/sidekiq_cron_schedule.yml](config/sidekiq_cron_schedule.yml) and [the worker file itself](app/workers/send_hourly_entries_worker.rb) (for Sentry monitor registration). Keep them in sync.
- **`Inspiration` rows named for import sources** ("OhLife", "Day One"…) are the FK target for imported entries. Keep them, including those of retired importers.
- **Body field stores HTML.** It holds the writer's own words: AI reflections are shown, never saved into the body. The only AI-written text that reaches it is a question the writer chooses to answer there ("Answer in Entry" on the web, "Sum Up & Add to Entry" in the iOS app, which also tidies their answers).
- **Default S3 image domain in the model is a CloudFront URL** (`d10r8m94hrfowu.cloudfront.net`). That's a real prod CDN — don't accidentally hardcode it elsewhere.

## 7. Hosting & operational context

- **Production runs on Railway.** Heroku is dead — the `Procfile`, `Aptfile`, and other Heroku-flavored bits are still present but only because they happen to also work on Railway / are lightweight to keep. Don't introduce Heroku-specific assumptions.
- **No external scheduler.** Sidekiq-Cron inside the Sidekiq worker is the source of truth. A separate Railway "Cron" service exists only as a fallback to reload schedules if Redis loses cron keys (see [AGENTS.md](AGENTS.md)).

## 8. Current product mode

**Active growth, not maintenance.**

A big marketing-page refresh just landed and Paul is hoping for growth. Competition is getting stronger because home-built journaling-with-AI is increasingly viable for technical users, so Dabble Me's edge is the *zero-friction email loop* + *years of trustworthy history* + *one-click connector install* from the Claude and ChatGPT directories.

Implications for agents:

- Marketing page (`app/views/welcome/*`, `public/marketing.css`) is a live surface that just got polished — don't degrade it.
- Performance, deliverability, and onboarding friction matter more than they would in pure maintenance mode.
- Proposing growth-relevant improvements (conversion, SEO, onboarding clarity, MCP directory listings) is welcome; proposing speculative architectural rewrites is not.

## 9. Things to be careful around

These are the bits Paul would be upset to discover an agent had quietly broken — codifying them so future agents don't have to guess:

- **The hourly send loop.** [SendHourlyEntriesWorker](app/workers/send_hourly_entries_worker.rb) is the heart of the product. It must keep running, keep its Sentry monitor in sync with the cron schedule, and keep swallowing per-user errors.
- **Email reply ingestion.** Mailgun → `email_processor` → Griddler → `Entry`. Every paying user depends on this round-trip working.
- **Per-user data integrity.** Entries go back to 2014 for some users. Any migration touching `entries`, `users`, or `hashtags` should be additive and reversible by default.
- **OhLife import compatibility.** That audience is part of why the product exists.
- **PRO downgrade flow.** OAuth/MCP access must be revoked when a user leaves PRO ([User#revoke_doorkeeper_oauth_if_downgraded_from_pro](app/models/user.rb), [UserDowngradeExpiredWorker](app/workers/user_downgrade_expired_worker.rb), [AppleSubscriptionRefreshWorker](app/workers/apple_subscription_refresh_worker.rb)).
- **Legacy payment paths (PayPal / Gumroad / Payhere).** Don't strip them — there are still "Forever" plan users from those eras.
- **The marketing page.** Just refreshed; treat as a live, load-bearing growth surface.
- **iOS app tokens vs. MCP gating.** `User#revoke_doorkeeper_access_tokens!(keep_mobile_app: true)` is for MCP-only eligibility changes (PRO downgrade). Credential changes must still revoke everything, app included.
- **MCP scopes, OAuth metadata, and tool descriptions.** These are read by the OpenAI/Claude plugin directories' review processes. Sloppy scope names or vague tool docs could get an update refused.
