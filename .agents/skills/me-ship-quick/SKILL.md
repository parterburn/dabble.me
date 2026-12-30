---
name: me-ship-quick
description: Fast path to production for tiny edits (copy, spacing, an icon, a typo). Checks that the diff really is tiny, then PR, CI, and merge without subagent review or a deploy watch. Use when the user asks for /me-ship-quick or a quick ship. Send anything bigger to /me-ship.
---

# Ship quick

For edits you can check by looking at them. CI still has to pass; what this skips is the subagent review, local specs, and the deploy watch.

Everything not said here follows `.agents/skills/me-ship/SKILL.md`: base `main`, guardrails, "Stop and ask a human when", resume and never restart, and the REST commands for cloud sessions.

## 1. Is it tiny?

Read the whole diff (`git diff origin/main...HEAD` plus uncommitted work). All of these must hold:

- Copy, punctuation, spacing, a color, an icon, an image, or an equally obvious one-liner.
- About 40 changed lines and 3 files at most, not counting `ios/TestFlight/WhatToTest.en-US.txt` and rebuilt CSS (`public/app-tailwind.css`, `public/marketing.css`).
- Nothing under `db/`, `config/`, `.github/`, `lib/`, `app/models/`, `app/controllers/`, or `app/workers/`, and nothing about auth, billing, encryption, exports, or who gets an email.
- No new or changed spec, and no behavior that needs one.
- No open review threads on the PR.

If one fails, say which in one line and switch to `/me-ship`. "Quick anyway" from the user in this conversation overrides the size limits only.

## 2. Do it

1. Do what was asked and nothing else. List anything else you noticed at the end.
2. Views restyled: `npm run build:css:app` (or `build:css` for marketing). `ios/` changed: rewrite `WhatToTest.en-US.txt`. Ruby changed: `bundle exec rubocop <files>`.
3. Look at it once when you can render it. No subagent and no second round.
4. Commit, push, and open a ready PR. First flag: `Shipped via /me-ship-quick: no subagent review, local specs, or deploy watch.`

If the user asks for several tiny edits in one conversation, put them in one PR.

## 3. CI, then merge

Wait for `app-css`, `vm-job`, `rubocop`, and `Brakeman Scan`. A diff under `ios/` also waits for Xcode Cloud's `DabbleMe | Pull Request | Test - iOS`, with no exceptions: one-line Swift edits have broken the TestFlight build before. If it doesn't run, follow `/me-ship` step 7.

Merge as in `/me-ship` step 9. On a real failure, fix it once; if it fails again, stop.

## 4. Report

One or two lines: the PR link, what changed, and that the deploy was not watched. End with `complete` (merged) or `blocked` (why).
