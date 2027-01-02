require "sidekiq/web"
require "sidekiq/cron/web"
Rails.application.routes.draw do
  use_doorkeeper do
    controllers(
      authorizations: "oauth/authorizations",
      tokens: "oauth/tokens",
      authorized_applications: "oauth/authorized_applications"
    )
    # Doorkeeper's own client admin screens (/oauth/applications) are off;
    # admins use /admin/oauth instead.
    skip_controllers :applications
  end

  # Font Awesome Slab icons, proxied from S3 so CSS masks stay same-origin.
  get 'icons/slab/:name', to: 'icons#show', as: :slab_icon, constraints: { name: /[a-z0-9-]+/, format: 'svg' }

  # Universal links: which pages the iOS app opens (MobileApp::LINK_PATHS).
  get '.well-known/apple-app-site-association', to: 'app_links#apple_app_site_association', format: false

  get '.well-known/oauth-protected-resource', to: 'oauth/metadata#protected_resource'
  get '.well-known/oauth-protected-resource/mcp', to: 'oauth/metadata#protected_resource'
  get '.well-known/oauth-authorization-server', to: 'oauth/metadata#authorization_server'
  get '.well-known/oauth-authorization-server/mcp', to: 'oauth/metadata#authorization_server'
  get '.well-known/webmcp', to: 'mcp/discovery#webmcp', format: false
  get '.well-known/webmcp.json', to: redirect(status: 301) { |_params, req|
    "#{req.protocol}#{req.host_with_port}/.well-known/webmcp"
  }, format: false
  get '.well-known/ai-catalog.json', to: 'mcp/discovery#ai_catalog', format: false
  get '.well-known/api-catalog', to: 'mcp/discovery#api_catalog'
  get '.well-known/mcp.json', to: 'mcp/discovery#server_card', format: false
  get '.well-known/agents.md', to: 'mcp/discovery#agents', format: false
  get 'mcp/server-card', to: 'mcp/discovery#server_card'
  match 'webmcp/tools/:name', to: 'mcp/discovery#invoke_tool', via: %i[get post options], constraints: { name: /[a-z0-9_]+/ }
  scope path: 'webmcp/journal', module: 'webmcp', as: :webmcp_journal do
    match 'session', to: 'journal#session_info', via: %i[get post]
    post 'search', to: 'journal#search'
    post 'list', to: 'journal#list'
    post 'analyze', to: 'journal#analyze'
  end

  namespace :oauth, defaults: { format: :json } do
    resources :registrations, only: :create
  end

  # iOS app API (see MobileApp, Api::V1::BaseController).
  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      # Native sign-in and sign-up hand back tokens; no token needed to call them.
      resource :session, only: :create
      get 'session/passkey', to: 'passkey_sessions#new'
      post 'session/passkey', to: 'passkey_sessions#create'
      # Passwordless: email a code (to any address, with or without an account), then enter it
      # to sign in, or to make the account (EmailSignIn).
      post 'session/code', to: 'email_codes#create'
      post 'session/code/verify', to: 'email_codes#verify'
      # A code to the signed-in account's address, for an account with no password to confirm
      # Delete Account or adding a passkey.
      resource :confirmation_code, only: :create
      resource :account_deletion, only: %i[show create]
      # Adding a passkey from the app (offered after a password sign-in, and in Settings).
      resources :passkeys, only: :create
      post 'passkeys/options', to: 'passkeys#options'
      # The devices signed in to the account, and Sign out of all devices.
      resources :device_sessions, only: %i[index destroy]
      delete 'device_sessions', to: 'device_sessions#destroy_all'
      resources :exports, only: :create
      get 'me', to: 'me#show'
      patch 'me', to: 'me#update'
      get 'today', to: 'today#show'
      get 'prompts', to: 'prompts#index'
      # Songs from Journaling Suggestions (artist + title only), matched on Spotify.
      resources :song_matches, only: :create
      resources :entries, only: %i[index show create update destroy] do
        collection do
          get :random
          get :on_this_day
          get :months
          get :days
          get :memory_days
          get :day
          get :recent
        end
        get :same_day, on: :member
      end
      get 'search', to: 'searches#show'
      get 'stats', to: 'stats#show'
      get 'stats/days', to: 'stats#days'
      get 'stats/entries', to: 'stats#entries'
      get 'reminders', to: 'reminders#show'
      get 'hashtags', to: 'hashtags#index'
      resource :email_schedule, only: %i[show update]
      resource :app_settings, only: %i[show update]
      get 'entry_template_library', to: 'entry_template_library#index'
      resources :dated_hashtags, only: %i[index create update destroy]
      resources :image_uploads, only: :create
      # In-app purchases and restores (StoreKit 2), checked with Apple (AppStore::Subscriptions).
      resources :apple_subscriptions, only: :create
      # The Plan page: the plan, and when a dabble.me (Stripe) plan renews.
      resource :plan, only: :show
    end
  end

  # Admin pages: behind Cloudflare Access when it's configured (CloudflareAccess),
  # for signed-in admins only, and after a recent passkey check (AdminAccess;
  # enforced in ApplicationController, and by AdminPasskeyGate for Sidekiq).
  constraints(CloudflareAccess) do
    authenticate :user, ->(u) { u.admin? } do
      resources :inspirations, path: '/admin/inspirations'
      resources :payments, path: '/admin/payments'
      get 'admin/users' => 'admin#users', as: 'admin_users'
      get 'admin/users/:id/edit' => 'admin#edit_user', as: 'edit_admin_user'
      patch 'admin/users/:id' => 'admin#update_user', as: 'admin_user'
      get 'admin/users/:id/delete_options' => 'admin#delete_user_options', as: 'delete_options_admin_user'
      delete 'admin/users/:id' => 'admin#destroy_user'
      post 'admin/users/:id/password_reset' => 'admin#send_password_reset', as: 'admin_user_password_reset'
      post 'admin/users/:id/upgrade_email' => 'admin#send_upgrade_email', as: 'admin_user_upgrade_email'
      post 'admin/users/:id/ignored_email_images' => 'admin#create_ignored_email_image', as: 'admin_user_ignored_email_images'
      delete 'admin/users/:id/ignored_email_images/:ignored_email_image_id' => 'admin#destroy_ignored_email_image', as: 'admin_user_ignored_email_image'
      get 'admin/stats' => 'admin#stats', as: 'admin_stats'
      post 'admin/stats/capture' => 'admin#capture_stats', as: 'capture_admin_stats'
      get 'admin/closing' => 'admin#closing', as: 'admin_closing'
      post 'admin/closing' => 'admin#announce_closing'
      delete 'admin/closing' => 'admin#cancel_closing'
      get 'admin/notices' => 'admin#notices', as: 'admin_notices'
      post 'admin/notices' => 'admin#create_notice'
      post 'admin/notices/preview' => 'admin#preview_notice', as: 'preview_admin_notice'
      get 'admin/oauth' => 'admin#oauth_apps', as: 'admin_oauth_apps'
      delete 'admin/oauth/:application_id' => 'admin#destroy_oauth_app', as: 'admin_oauth_app'
      mount AdminPasskeyGate.new(Sidekiq::Web) => "/sidekiq"
    end
  end

  # Account Security's Sessions list (SignedInDevicesController).
  # A new email waits in users.pending_email until a code sent there is entered (EmailChangesController).
  get 'security/email'           => 'email_changes#show', as: 'email_change'
  post 'security/email'          => 'email_changes#update'
  post 'security/email/resend'   => 'email_changes#resend', as: 'resend_email_change'
  delete 'security/email'        => 'email_changes#destroy'
  # Whether AI assistants in the browser may use the journal tools (BrowserAiSettingsController).
  resource :browser_ai_setting, path: "security/browser-ai", only: %i[create destroy]
  delete 'security/sessions'     => 'signed_in_devices#destroy_all', as: 'signed_in_devices'
  delete 'security/sessions/:id' => 'signed_in_devices#destroy', as: 'signed_in_device'

  devise_for :users, controllers: { registrations: 'registrations', sessions: 'sessions', passwords: 'passwords' }
  get '/users/:id', to: redirect('/security'), as: 'user'

  devise_scope :user do
    post "/validate_otp", to: "sessions#validate_otp", as: "validate_otp"
  end

  # Passwordless sign-in and sign-up: the emailed code (EmailCodesController, EmailSignIn).
  post 'users/sign_in/code', to: 'email_codes#create', as: 'email_codes'
  get 'users/sign_in/code', to: 'email_codes#show', as: 'email_code'
  post 'users/sign_in/code/verify', to: 'email_codes#verify', as: 'verify_email_code'
  post 'users/sign_in/code/resend', to: 'email_codes#resend', as: 'resend_email_code'
  # An emailed code for a signed-in account with no password, to confirm a change.
  # "Email me a code" submits the form it sits in (PUT on Account Security, DELETE on the delete page).
  match 'users/confirmation_code', to: 'confirmation_codes#create', as: 'confirmation_code', via: %i[post put patch delete]
  post 'users/confirmation_code/verify', to: 'confirmation_codes#verify', as: 'verify_confirmation_code'

  namespace :passkeys do
    # Offered once per browser after a web sign-in (PasskeyOffer).
    resource :offer, only: :show
    resources :registrations, only: [:new, :create, :destroy]
    resources :sessions, only: [:new, :create]
    resource :verification, only: [:new, :create] do
      get :options
    end
  end

  # The unsubscribe link in product-update emails (EmailUpdatesController).
  # The "stop further notices" link in a service notice (NoticeStopsController).
  get 'notices/stop', to: 'notice_stops#show', as: 'notice_stop'
  post 'notices/stop', to: 'notice_stops#create'
  get 'updates/unsubscribe', to: 'email_updates#show', as: 'email_updates'
  post 'updates/unsubscribe', to: 'email_updates#destroy'

  # Settings → Entry templates (EntryTemplatesController). Before settings/:user_key.
  scope "settings" do
    # The daily reminder on this Android phone (PushRemindersController).
    resource :push_reminder, path: "daily-reminder", only: %i[update destroy]
    resources :entry_templates, path: "templates", only: %i[index new create edit update destroy] do
      patch :move, on: :member
      collection do
        post "library/:key", action: :add, as: :add
        patch :reminder
        delete :hint, action: :dismiss_hint
      end
    end
  end

  devise_scope :user do
    get 'settings/mcp', to: redirect { |_params, req| "#{req.protocol}#{req.host_with_port}/mcp-server" }
    get 'settings/delete-account'  => 'registrations#delete_account', as: 'delete_account'
    # Before settings/:user_key, which would otherwise match this path.
    get 'settings/plan-renewal'    => 'registrations#plan_renewal', as: 'plan_renewal'
    get 'settings/posting-address' => 'registrations#posting_address', as: 'posting_address'
    post 'settings/posting-address/reset' => 'registrations#reset_posting_address', as: 'reset_posting_address'
    # Emails link to settings?token=<signed token>. Emails from before November
    # 2026 put the posting address in the path; those only lead to log in now.
    get 'settings'                 => 'registrations#settings', as: 'settings'
    get 'settings/:user_key'       => 'registrations#settings'
    get 'security'                 => 'registrations#security', as: 'security'
    # A gift of PRO (Gift). Signed out, the page is a sign-up form; signed in, a redeem button.
    get 'gift/:code'               => 'registrations#gift', as: 'gift', constraints: { code: %r{[^/]+} }, format: false
    post 'gift/:code'              => 'registrations#redeem_gift', as: 'redeem_gift', constraints: { code: %r{[^/]+} }, format: false
    match 'unsubscribe'            => 'registrations#unsubscribe', as: 'unsubscribe', via: [:put]
  end

  get 'entries/import/(:type)'   => 'import#show', as: 'import'
  match 'entries/import/(:type)' => 'import#update', via: [:put], as: 'import_process'
  # The Export page; with .md, the journal as Markdown straight away.
  get 'entries/export'   => 'exports#new', as: 'export_entries'
  post 'entries/export'  => 'exports#create'
  # Where an "export is ready" email leads (ExportsController).
  get 'exports/:token'          => 'exports#show', as: 'export'
  get 'exports/:token/download' => 'exports#download', as: 'download_export'
  get 'entries/calendar' => 'entries#calendar', as: 'entries_calendar'
  # What the editor looks up as it's used (entry_editor.js).
  get 'entries/editor/tags',            to: 'entry_editor#tags', as: 'entry_editor_tags'
  get 'entries/editor/day',             to: 'entry_editor#day',  as: 'entry_editor_day'

  get 'past(/:anything)',               to: redirect('/entries')
  get 'entries/emotion(/:anything)',    to: redirect('/entries') # sentiment tags were removed
  get 'entries/ai',                     to: redirect('/entries') # stored AI replies were removed
  get 'entries/songs(/:year)',          to: 'entries#spotify', as: 'spotify', constraints: { year: /\d{4}/ }
  get 'entries/on_this_day',            to: 'entries#on_this_day', as: 'on_this_day_entries'
  get 'entries/random',                 to: 'entries#random', as: 'random_entry'
  get 'entries/:year/:month/:day',      to: 'entries#show',  as: 'day_entry'
  post 'entries/:id/reflection',        to: 'entries#reflection', as: 'entry_reflection'
  match 'entries/:id/image_error'   => 'entries#dismiss_image_error', as: 'dismiss_entry_image_error', via: [:delete]
  resources :entries, except: [:show]
  get 'entries/(:group)(/:subgroup)',   to: 'entries#index',  as: 'group_entries'
  get 'today',                          to: 'entries#today', as: 'today'
  # The first page after sign-up asks for an entry (entries/_no_entries).
  post 'today',                         to: 'today_entries#create', as: 'today_entry'
  get 'rewind/(:year)',                 to: 'entries#review', as: 'rewind'
  get 'review(/:year)',                 to: redirect { |params, _| ["/rewind", params[:year].to_s[/\A\d{4}\z/]].compact.join("/") }
  get 'play',                           to: redirect('/entries/songs')
  get 'search',                         to: 'searches#show'
  get 'write',                          to: redirect('/entries/new')
  get 'goodbye',                        to: 'welcome#goodbye'
  get 'privacy',                        to: 'welcome#privacy'
  get 'terms',                          to: 'welcome#terms'
  get 'support',                        to: 'welcome#support'
  get 'mcp-server',                     to: 'welcome#mcp_server', as: :mcp_server_docs
  get 'mcp-server/developers',          to: 'welcome#mcp_server_developers', as: :mcp_server_developer_docs
  get 'dabble-me-vs-day-one-ai-journaling', to: 'welcome#day_one_ai_journaling', as: :day_one_ai_journaling
  get 'day-one-alternative',            to: 'welcome#day_one_alternative', as: :day_one_alternative
  get 'best-journaling-apps-with-mcp',  to: 'welcome#best_journaling_apps_with_mcp', as: :best_journaling_apps_with_mcp
  get 'journal-app',                    to: 'welcome#journal_app', as: :journal_app
  get 'how-to-start-journaling',        to: 'welcome#how_to_start_journaling', as: :how_to_start_journaling
  match 'mcp', to: 'mcp#invoke', via: %i[get post], format: :json, as: :mcp

  # Redirects for old routes
  get 'features',                       to: redirect('/#features')
  get 'faqs',                           to: redirect('/support')
  get 'pricing',                        to: redirect('/#pricing')
  get 'subscribe',                      to: "welcome#subscribe"
  get 'pro',                            to: redirect('/subscribe')
  # No new payments once a closing is announced (SiteClosure). Temporary
  # redirects, because a browser keeps a 301 for good: it would go on sending
  # people to the payment link after a closing, or to /goodbye after one is
  # called off, without asking the server again.
  get 'pay',                            to: redirect(status: 302) { SiteClosure.announced? ? '/goodbye' : ENV['PAYMENT_LINK'] }
  get 'pay/:amount',                    to: redirect(status: 302) { |params, _req|
    SiteClosure.announced? ? '/goodbye' : "#{ENV['PAYMENT_LINK']}?prefilled_amount=#{params[:amount].to_i * 100}"
  }, constraints: { amount: /\d+/ }
  match 'payment_notify',               to: 'payments#payment_notify', via: [:post]
  get 'ohlife-alternative',             to: 'welcome#ohlife_alternative'
  post 'email_processor',               to: 'inbound_emails#create'
  post 'email_events',                  to: 'email_events#create'

  post "checkout", to: "payments#checkout", as: "checkout"
  get "checkout/:plan", to: "payments#chosen_plan", as: "chosen_plan", constraints: { plan: /yearly|monthly|lifetime/ }
  get "success", to: "payments#success"
  get "billing", to: "payments#billing", as: "billing"
  get "billing/cancel", to: "payments#cancel", as: "cancel_subscription"
  post "billing/cancel", to: "payments#confirm_cancel"
  get "billing/pay", to: "failed_payments#show", as: "failed_payment"
  mount StripeEvent::Engine, at: "/stripe_events"
  # App Store Server Notifications V2 (AppStore::Notification).
  post 'app_store/notifications', to: 'app_store/notifications#create', as: 'app_store_notifications'
  # What the content security policy would have blocked, from browsers (CspReport).
  post 'csp_reports', to: 'csp_reports#create', format: false
  get '/health_check', to: proc { [200, {}, ['success']] }

  root 'welcome#index'

  match '/404', to: 'errors#not_found', via: :all
  match '/422', to: 'errors#unprocessable_entity', via: :all
  match '/500', to: 'errors#internal_server_error', via: :all
  match '/504', to: 'errors#timeout', via: :all
end
