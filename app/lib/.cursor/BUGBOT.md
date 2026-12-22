# Bugbot rules

Learned rules for parterburn/dabble.me that apply when a reviewed change is under `app/lib/`.

## Entries: a remote image in the body is not rendered or exported as an image

Applies to: `app/helpers/`, `app/services/`, `app/lib/`

An entry's photo is `entry.image`. An `<img>` in the body (a plain-text email, or HTML pasted into the editor) is loaded from someone else's server when that HTML is shown. `ReverseMarkdown` turns the same tag into `![](url)`, and a Markdown preview loads that too. `format_body`, the HTML export, and the Markdown export all drop body images. The entry's own photo is added beside the body. Do not put `img` or `src` back on those allow lists, and do not pass the raw body to `ReverseMarkdown`.

# BAD: `sanitize body, tags: %w(img), attributes: %w(src)` or `ReverseMarkdown.convert(entry.formatted_body)`
# GOOD: leave `img` off the allow list, and strip `<img>` before `ReverseMarkdown`

Introduced in #395.

## Billing: a partial Lifetime refund still grants a purchase that was never recorded

Applies to: `app/lib/`

`StripeLifetime::Returns.grantable?` decides whether a paid Lifetime Checkout Session may grant PRO. A full refund or a lost dispute must not grant, including when an old `/success` link is opened again. A partial refund is different: most of the money is still ours, and the PR that added this check said Lifetime stays. Treating every partial refund as "do not grant" leaves a buyer on Free when the refund webhook or a delayed fulfill runs before the payment row exists. After Lifetime was granted, a partial refund still must not put it back if the plan was later changed by hand.

# BAD: `when :partly_refunded then Ledger.returned?(session)`
# GOOD: `when :partly_refunded then payment = Ledger.find(session); payment.nil? || Ledger.noted?(payment)`

Production bug, fixed in the review of #513.
