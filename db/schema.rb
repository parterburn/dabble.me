# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_30_213000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "ai_usages", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "model", null: false
    t.integer "input_tokens", default: 0, null: false
    t.integer "output_tokens", default: 0, null: false
    t.decimal "cost_usd", precision: 12, scale: 6
    t.datetime "created_at", null: false
    t.index ["user_id", "created_at"], name: "index_ai_usages_on_user_id_and_created_at"
  end

  create_table "app_store_notifications", force: :cascade do |t|
    t.string "notification_uuid", null: false
    t.string "notification_type", null: false
    t.string "subtype"
    t.string "environment"
    t.string "original_transaction_id"
    t.datetime "signed_at"
    t.datetime "processed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["notification_uuid"], name: "index_app_store_notifications_on_notification_uuid", unique: true
    t.index ["original_transaction_id"], name: "index_app_store_notifications_on_original_transaction_id"
  end

  create_table "apple_subscriptions", force: :cascade do |t|
    t.bigint "user_id"
    t.string "original_transaction_id", null: false
    t.string "environment", null: false
    t.string "product_id", null: false
    t.string "last_transaction_id"
    t.uuid "app_account_token"
    t.string "ownership_type"
    t.integer "status"
    t.datetime "expires_at"
    t.datetime "grace_period_expires_at"
    t.datetime "revoked_at"
    t.boolean "auto_renew"
    t.string "auto_renew_product_id"
    t.datetime "state_signed_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["original_transaction_id"], name: "index_apple_subscriptions_on_original_transaction_id", unique: true
    t.index ["user_id"], name: "index_apple_subscriptions_on_user_id"
  end

  create_table "business_metric_snapshots", force: :cascade do |t|
    t.date "captured_on", null: false
    t.integer "mrr_cents", default: 0, null: false
    t.integer "arr_cents", default: 0, null: false
    t.integer "gross_new_mrr_cents", default: 0, null: false
    t.integer "churned_mrr_cents", default: 0, null: false
    t.integer "cash_collected_cents", default: 0, null: false
    t.integer "recurring_subscriber_count", default: 0, null: false
    t.integer "new_subscriber_count", default: 0, null: false
    t.integer "canceled_subscriber_count", default: 0, null: false
    t.integer "lifetime_subscriber_count", default: 0, null: false
    t.integer "active_pro_7d", default: 0, null: false
    t.integer "active_pro_30d", default: 0, null: false
    t.integer "active_pro_90d", default: 0, null: false
    t.integer "active_pro_365d", default: 0, null: false
    t.integer "active_free_7d", default: 0, null: false
    t.integer "active_free_30d", default: 0, null: false
    t.integer "active_free_90d", default: 0, null: false
    t.integer "active_free_365d", default: 0, null: false
    t.integer "paid_inactive_30d", default: 0, null: false
    t.integer "paid_inactive_90d", default: 0, null: false
    t.integer "signups_30d", default: 0, null: false
    t.integer "first_entry_72h_30d", default: 0, null: false
    t.integer "three_entry_14d_30d", default: 0, null: false
    t.decimal "first_entry_activation_rate", precision: 6, scale: 4
    t.decimal "three_entry_activation_rate", precision: 6, scale: 4
    t.integer "email_sent_count", default: 0, null: false
    t.integer "email_failed_count", default: 0, null: false
    t.integer "email_replies_count", default: 0, null: false
    t.decimal "email_delivery_rate", precision: 6, scale: 4
    t.decimal "email_reply_rate", precision: 6, scale: 4
    t.jsonb "plan_breakdown", default: {}, null: false
    t.jsonb "acquisition_breakdown", default: {}, null: false
    t.jsonb "subscriber_map", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "mcp_connected_users", default: 0, null: false
    t.integer "mcp_active_users_7d", default: 0, null: false
    t.integer "mcp_active_users_30d", default: 0, null: false
    t.integer "mcp_tool_calls", default: 0, null: false
    t.jsonb "mcp_tool_breakdown", default: {}, null: false
    t.index ["captured_on"], name: "index_business_metric_snapshots_on_captured_on", unique: true
  end

  create_table "email_codes", force: :cascade do |t|
    t.string "purpose", null: false
    t.string "email_digest", null: false
    t.bigint "user_id"
    t.string "code_digest", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "expires_at", null: false
    t.datetime "used_at"
    t.datetime "created_at", null: false
    t.index ["email_digest", "purpose", "created_at"], name: "index_email_codes_on_email_digest_and_purpose_and_created_at"
    t.index ["expires_at"], name: "index_email_codes_on_expires_at"
    t.index ["user_id"], name: "index_email_codes_on_user_id"
  end

  create_table "encryption_checks", force: :cascade do |t|
    t.text "value", null: false
    t.text "lookup", null: false
    t.boolean "singleton", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["singleton"], name: "index_encryption_checks_on_singleton", unique: true
  end

  create_table "entries", id: :serial, force: :cascade do |t|
    t.datetime "date", precision: nil, null: false
    t.text "body"
    t.text "original_email_body"
    t.integer "inspiration_id"
    t.integer "user_id"
    t.datetime "created_at", precision: nil
    t.datetime "updated_at", precision: nil
    t.string "image"
    t.jsonb "songs", default: [], array: true
    t.jsonb "original_email", default: {}
    t.jsonb "sentiment", default: [], array: true
    t.datetime "uploading_image_at", precision: nil
    t.text "image_error"
    t.integer "word_count"
    t.index "user_id, ((date)::date)", name: "index_entries_on_user_id_and_day", unique: true
    t.index ["inspiration_id"], name: "index_entries_on_inspiration_id"
    t.index ["user_id", "date"], name: "index_entries_on_user_id_and_date", order: { date: :desc }
    t.index ["user_id"], name: "index_entries_on_user_id"
  end

  create_table "entry_submissions", force: :cascade do |t|
    t.integer "user_id", null: false
    t.integer "entry_id"
    t.uuid "client_key", null: false
    t.datetime "created_at", null: false
    t.index ["entry_id"], name: "index_entry_submissions_on_entry_id"
    t.index ["user_id", "client_key"], name: "index_entry_submissions_on_user_id_and_client_key", unique: true
  end

  create_table "exports", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "token", null: false
    t.string "status", default: "preparing", null: false
    t.string "scope", default: "all", null: false
    t.text "search_term"
    t.string "storage_key"
    t.integer "entry_count", default: 0, null: false
    t.integer "image_count", default: 0, null: false
    t.integer "skipped_image_count", default: 0, null: false
    t.bigint "byte_size"
    t.datetime "expires_at"
    t.datetime "downloaded_at"
    t.integer "download_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_exports_on_expires_at"
    t.index ["token"], name: "index_exports_on_token", unique: true
    t.index ["user_id"], name: "index_exports_on_user_id"
  end

  create_table "gift_redemptions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "code", null: false
    t.datetime "expires_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "reminded_at"
    t.index ["code"], name: "index_gift_redemptions_on_code"
    t.index ["user_id"], name: "index_gift_redemptions_on_user_id", unique: true
  end

  create_table "hashtags", force: :cascade do |t|
    t.bigint "user_id"
    t.string "tag"
    t.date "date"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_hashtags_on_user_id"
  end

  create_table "ignored_email_images", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "kind", null: false
    t.string "pattern"
    t.string "image_url"
    t.binary "fingerprint"
    t.float "aspect_ratio"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_ignored_email_images_on_user_id"
  end

  create_table "inspirations", id: :serial, force: :cascade do |t|
    t.string "category"
    t.text "body"
    t.datetime "created_at", precision: nil
    t.datetime "updated_at", precision: nil
  end

  create_table "mcp_tool_invocations", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "tool_name", null: false
    t.string "source", default: "oauth", null: false
    t.boolean "success", default: true, null: false
    t.integer "result_count"
    t.integer "duration_ms"
    t.bigint "oauth_application_id"
    t.datetime "created_at", precision: nil, null: false
    t.index ["created_at"], name: "index_mcp_tool_invocations_on_created_at"
    t.index ["oauth_application_id"], name: "index_mcp_tool_invocations_on_oauth_application_id"
    t.index ["source", "created_at"], name: "index_mcp_tool_invocations_on_source_and_created_at"
    t.index ["tool_name", "created_at"], name: "index_mcp_tool_invocations_on_tool_name_and_created_at"
    t.index ["user_id", "created_at"], name: "index_mcp_tool_invocations_on_user_id_and_created_at"
    t.index ["user_id"], name: "index_mcp_tool_invocations_on_user_id"
  end

  create_table "newsletter_deliveries", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "newsletter", null: false
    t.string "variant", null: false
    t.datetime "created_at", null: false
    t.index ["newsletter"], name: "index_newsletter_deliveries_on_newsletter"
    t.index ["user_id", "newsletter"], name: "index_newsletter_deliveries_on_user_id_and_newsletter", unique: true
  end

  create_table "oauth_access_grants", force: :cascade do |t|
    t.bigint "resource_owner_id", null: false
    t.bigint "application_id", null: false
    t.string "token", null: false
    t.integer "expires_in", null: false
    t.text "redirect_uri", null: false
    t.string "scopes", default: "", null: false
    t.datetime "created_at", precision: nil, null: false
    t.datetime "revoked_at", precision: nil
    t.string "code_challenge"
    t.string "code_challenge_method"
    t.index ["application_id"], name: "index_oauth_access_grants_on_application_id"
    t.index ["resource_owner_id"], name: "index_oauth_access_grants_on_resource_owner_id"
    t.index ["token"], name: "index_oauth_access_grants_on_token", unique: true
  end

  create_table "oauth_access_tokens", force: :cascade do |t|
    t.bigint "resource_owner_id"
    t.bigint "application_id", null: false
    t.string "token", null: false
    t.string "refresh_token"
    t.integer "expires_in"
    t.string "scopes"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "revoked_at", precision: nil
    t.bigint "user_session_id"
    t.bigint "refresh_chain_id"
    t.index ["application_id"], name: "index_oauth_access_tokens_on_application_id"
    t.index ["refresh_chain_id"], name: "index_oauth_access_tokens_on_refresh_chain_id"
    t.index ["refresh_token"], name: "index_oauth_access_tokens_on_refresh_token", unique: true
    t.index ["resource_owner_id"], name: "index_oauth_access_tokens_on_resource_owner_id"
    t.index ["token"], name: "index_oauth_access_tokens_on_token", unique: true
    t.index ["user_session_id"], name: "index_oauth_access_tokens_on_user_session_id"
  end

  create_table "oauth_applications", force: :cascade do |t|
    t.string "name", null: false
    t.string "uid", null: false
    t.string "secret"
    t.text "redirect_uri", null: false
    t.string "scopes", default: "", null: false
    t.boolean "confidential", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "owner_id"
    t.string "owner_type"
    t.index ["owner_id", "owner_type"], name: "index_oauth_applications_on_owner_id_and_owner_type"
    t.index ["uid"], name: "index_oauth_applications_on_uid", unique: true
  end

  create_table "payments", id: :serial, force: :cascade do |t|
    t.integer "user_id"
    t.decimal "amount", precision: 8, scale: 2, default: "0.0"
    t.text "comments"
    t.datetime "date", precision: nil
    t.datetime "created_at", precision: nil
    t.datetime "updated_at", precision: nil
    t.string "stripe_invoice_id"
    t.string "apple_transaction_id"
    t.index ["apple_transaction_id"], name: "index_payments_on_apple_transaction_id", unique: true, where: "(apple_transaction_id IS NOT NULL)"
    t.index ["stripe_invoice_id"], name: "index_payments_on_stripe_invoice_id", unique: true, where: "(stripe_invoice_id IS NOT NULL)"
    t.index ["user_id"], name: "index_payments_on_user_id"
  end

  create_table "push_reminders", force: :cascade do |t|
    t.integer "user_id", null: false
    t.bigint "user_session_id", null: false
    t.text "endpoint", null: false
    t.string "endpoint_digest", null: false
    t.text "p256dh_key", null: false
    t.text "auth_key", null: false
    t.integer "hour", null: false
    t.date "last_sent_on"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["endpoint_digest"], name: "index_push_reminders_on_endpoint_digest", unique: true
    t.index ["user_id"], name: "index_push_reminders_on_user_id"
    t.index ["user_session_id"], name: "index_push_reminders_on_user_session_id", unique: true
  end

  create_table "service_notice_deliveries", force: :cascade do |t|
    t.bigint "service_notice_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "stopped_at"
    t.index ["service_notice_id", "user_id"], name: "index_service_notice_deliveries_on_notice_and_user", unique: true
    t.index ["user_id"], name: "index_service_notice_deliveries_on_user_id"
  end

  create_table "service_notices", force: :cascade do |t|
    t.text "message"
    t.bigint "sent_by_id"
    t.integer "recipients_count", default: 0, null: false
    t.date "sent_on", null: false
    t.datetime "created_at", null: false
    t.index ["sent_on"], name: "index_service_notices_on_sent_on", unique: true
  end

  create_table "site_closures", force: :cascade do |t|
    t.date "closes_on", null: false
    t.bigint "announced_by_id"
    t.boolean "singleton", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["singleton"], name: "index_site_closures_on_singleton", unique: true
  end

  create_table "user_sessions", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "kind", null: false
    t.string "token_digest"
    t.string "browser"
    t.string "os"
    t.string "city"
    t.string "region"
    t.string "country"
    t.datetime "last_active_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["last_active_at"], name: "index_user_sessions_on_last_active_at"
    t.index ["token_digest"], name: "index_user_sessions_on_token_digest", unique: true
    t.index ["user_id"], name: "index_user_sessions_on_user_id"
  end

  create_table "users", id: :serial, force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at", precision: nil
    t.datetime "remember_created_at", precision: nil
    t.integer "sign_in_count", default: 0, null: false
    t.datetime "current_sign_in_at", precision: nil
    t.datetime "last_sign_in_at", precision: nil
    t.inet "current_sign_in_ip"
    t.inet "last_sign_in_ip"
    t.datetime "created_at", precision: nil
    t.datetime "updated_at", precision: nil
    t.string "first_name"
    t.string "last_name"
    t.string "send_timezone", default: "Mountain Time (US & Canada)"
    t.boolean "send_past_entry", default: true
    t.integer "emails_sent", default: 0
    t.integer "emails_received", default: 0
    t.time "send_time", default: "2000-01-01 20:00:00", null: false
    t.string "user_key"
    t.text "plan", default: "Free"
    t.string "gumroad_id"
    t.string "referrer"
    t.string "past_filter"
    t.boolean "way_back_past_entries", default: true
    t.string "payhere_id"
    t.string "stripe_id"
    t.string "failed_attempts", default: "0", null: false
    t.string "unlock_token"
    t.datetime "locked_at", precision: nil
    t.integer "emails_bounced", default: 0
    t.text "frequency", default: ["Sun"], array: true
    t.text "previous_frequency", default: [], array: true
    t.datetime "last_sent_at", precision: nil
    t.boolean "admin", default: false
    t.boolean "ai_opt_in", default: false
    t.boolean "ai_opt_out", default: false, null: false
    t.boolean "send_as_ai", default: false
    t.string "otp_auth_secret"
    t.string "otp_recovery_secret"
    t.boolean "otp_enabled", default: false, null: false
    t.boolean "otp_mandatory", default: false, null: false
    t.datetime "otp_enabled_on", precision: nil
    t.integer "otp_failed_attempts", default: 0, null: false
    t.integer "otp_recovery_counter", default: 0, null: false
    t.string "otp_persistence_seed"
    t.string "otp_session_challenge"
    t.datetime "otp_challenge_expires", precision: nil
    t.datetime "deleted_at", precision: nil
    t.string "image_key", null: false
    t.boolean "send_updates", default: true, null: false
    t.text "app_settings"
    t.uuid "apple_account_token"
    t.string "signup_platform"
    t.datetime "email_verified_at"
    t.datetime "email_changed_at"
    t.string "session_salt"
    t.string "pending_email"
    t.datetime "pro_trial_ends_at"
    t.datetime "pro_trial_reminded_at"
    t.string "signup_campaign"
    t.string "signup_landing_page"
    t.datetime "payment_failed_at"
    t.string "payment_failed_invoice_id"
    t.text "payment_failed_url"
    t.datetime "payment_last_try_at"
    t.index ["apple_account_token"], name: "index_users_on_apple_account_token", unique: true
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["image_key"], name: "index_users_on_image_key", unique: true
    t.index ["otp_challenge_expires"], name: "index_users_on_otp_challenge_expires"
    t.index ["otp_session_challenge"], name: "index_users_on_otp_session_challenge", unique: true
    t.index ["plan"], name: "index_users_on_plan"
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["user_key"], name: "index_users_on_user_key", unique: true
  end

  create_table "webauthn_credentials", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "external_id"
    t.string "public_key"
    t.string "nickname"
    t.bigint "sign_count"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["external_id"], name: "index_webauthn_credentials_on_external_id"
    t.index ["user_id"], name: "index_webauthn_credentials_on_user_id"
  end

  add_foreign_key "ai_usages", "users", on_delete: :cascade
  add_foreign_key "apple_subscriptions", "users", on_delete: :nullify
  add_foreign_key "email_codes", "users", on_delete: :cascade
  add_foreign_key "entry_submissions", "entries", on_delete: :nullify
  add_foreign_key "entry_submissions", "users", on_delete: :cascade
  add_foreign_key "exports", "users", on_delete: :cascade
  add_foreign_key "gift_redemptions", "users", on_delete: :cascade
  add_foreign_key "ignored_email_images", "users", on_delete: :cascade
  add_foreign_key "mcp_tool_invocations", "users", on_delete: :cascade
  add_foreign_key "newsletter_deliveries", "users", on_delete: :cascade
  add_foreign_key "oauth_access_grants", "oauth_applications", column: "application_id"
  add_foreign_key "oauth_access_grants", "users", column: "resource_owner_id"
  add_foreign_key "oauth_access_tokens", "oauth_applications", column: "application_id"
  add_foreign_key "oauth_access_tokens", "users", column: "resource_owner_id"
  add_foreign_key "push_reminders", "user_sessions", on_delete: :cascade
  add_foreign_key "push_reminders", "users", on_delete: :cascade
  add_foreign_key "service_notice_deliveries", "service_notices", on_delete: :cascade
  add_foreign_key "service_notice_deliveries", "users", on_delete: :cascade
  add_foreign_key "user_sessions", "users", on_delete: :cascade
  add_foreign_key "webauthn_credentials", "users"
end
