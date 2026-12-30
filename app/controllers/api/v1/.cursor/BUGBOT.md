# Bugbot rules

Learned rules for parterburn/dabble.me that apply when a reviewed change is under `app/controllers/api/v1/`.

## API: JSON null is omitted, not a value, on a partial update

Applies to: `app/controllers/api/v1/`, `ios/`

A PATCH that changes one field must leave the others as they are. Swift's synthesized `Encodable` writes a nil optional as JSON `null`, and `params.key?` is true for that key, so a null is easy to mistake for "the client sent this." `#305` mapped a null `entry_template` to `[]`, a null `entry_template_auto` to false, and rejected a null `widget_content`. The iOS app sends one account setting at a time and leaves the others nil, so a widget change erased the template and a template change never saved. Ignore null (treat the key as absent). An emptied template is `[]`. A switch that is off is `false`, not null. On the client, encode with `encodeIfPresent` so an unset field is left out of the body.

# BAD: `settings['entry_template'] = [] if params[:entry_template].nil?`
# GOOD: `return unless params.key?(key) && !params[key].nil?`

Introduced in #305.

## API: a merge holds both entries until the source is gone

Applies to: `app/controllers/api/v1/`

`PATCH /api/v1/entries/:id` with `merge: true` writes the kept day's entry and deletes the one that moved. `lock` outside a transaction is released when that SELECT ends, so an email or another save can land after `base_version` matched and before the delete. Those words are then gone. Lock both rows inside one transaction, read the bodies again, and compare `base_version` there. A repeated `client_key` answers with the entry that was kept.

# BAD: `render_changed_since_base` and then `other.save` with no surrounding transaction
# GOOD: `Entry.transaction { lock both entries; render_changed_since_base; save the kept entry; delete the source }`

From the review of #721.
