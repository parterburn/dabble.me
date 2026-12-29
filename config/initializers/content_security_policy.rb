# What a page may load, as a second layer of protection if a harmful script ever gets into one.
# Report-only: browsers block nothing yet, and tell /csp_reports what they would have blocked
# (CspReportsController). See "Content security policy" in AGENTS.md.
#
# An inline <script> needs nonce="<%= content_security_policy_nonce %>", and an onclick="" (or any
# on… attribute) can't have one: add the listener from a script instead.
Rails.application.config.content_security_policy do |policy|
  policy.default_src     :self
  # Turnstile's captcha on Log in and Sign up. Admin Stats adds Google's charts (AdminController).
  policy.script_src      :self, "https://challenges.cloudflare.com"
  policy.frame_src       :self, "https://challenges.cloudflare.com", "https://open.spotify.com"
  # Style attributes are everywhere (the editor writes them too), so inline styles stay allowed.
  policy.style_src       :self, :unsafe_inline, "https://fonts.googleapis.com"
  policy.font_src        :self, :data, "https://fonts.gstatic.com"
  # Photos: resized ones come from dabble.me, full-size ones from the CDN (Entry::CDN_HOST),
  # and one just picked is a blob.
  policy.img_src         :self, :data, :blob, "https://dabble.me", "https://d10r8m94hrfowu.cloudfront.net"
  policy.object_src      :none
  policy.base_uri        :self
  policy.frame_ancestors :self
  # Browsers check where a form's redirect goes too: Checkout and the billing pages are Stripe's.
  # Signing in can end at a connected app, so those pages leave this out (ApplicationController).
  policy.form_action     :self, "https://checkout.stripe.com", "https://billing.stripe.com"
  policy.report_uri      "/csp_reports"
end

Rails.application.config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
# Scripts only: a nonce on style-src would switch off its 'unsafe-inline'.
Rails.application.config.content_security_policy_nonce_directives = %w[script-src]
Rails.application.config.content_security_policy_report_only = true
