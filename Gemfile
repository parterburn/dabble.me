source 'https://rubygems.org'

ruby File.read(File.expand_path '../.ruby-version', __FILE__).strip.sub /\-p[0-9]+$/, '' # Read the rbenv version file
gem 'rails', '~> 8.1.4'

gem "csv"                      # Ruby 3.4 stdlib extraction - required by ActiveSupport
gem "drb"                      # Ruby 3.4 stdlib extraction - required by ActiveSupport
gem "irb"                      # Ruby 3.4 stdlib extraction - required by `rails console`
gem "logger"                   # Ruby 3.4 stdlib extraction - required by ActiveSupport, see config/boot.rb
gem "ostruct"                  # Ruby 3.4 stdlib extraction - required by file_validators
gem "rdoc"                     # Ruby 3.4 stdlib extraction - required by irb

gem 'puma', '~> 7'
gem 'pg', '~> 1.6'
# gem 'barnes'

# users
gem "devise", "~> 5.0"
gem "devise-otp", "~> 2.1"
gem "webauthn"
gem "turnstile-captcha", require: "turnstile"

gem 'addressable' # better URI checking
# gem 'sinatra', '~> 2.0', '>= 2.0.8.1'
gem 'combined_time_select'
gem 'jekyll-timeago'

gem "rails-html-sanitizer", "~> 1.7"
gem 'tzinfo-data'

# email parsing
gem 'email_reply_trimmer'
gem 'griddler-mailgun', '~> 1.1', '>= 1.1.1'
gem 'griddler', '~> 1.5.2'
gem "charlock_holmes", "~> 0.7.9" # text encoding detection for email parsing

gem 'mailgun_rails'
gem "ruby_llm", "~> 2.1.1" # Claude reflections (Entry::AiAssistant)

gem 'groupdate' # Admin Stats
gem 'rack-utf8_sanitizer', '~> 1.8'
gem 'rest-client' # RESTClient
gem 'rubyzip', '~> 3.4'
gem 'summernote-rails', '~> 0.8.20.0', git: "https://github.com/parterburn/summernote-rails"
gem 'words_counted', '~> 1.0', '>= 1.0.3' # Year in Review
# zip-zip shim removed - rubyzip 3.x uses modern Zip::File API
gem "chartkick", "~> 5"
gem "loofah", ">= 2.5"

gem "kaminari", ">= 1.2.1" # pagination

 # Image Uploads
gem 'fog-aws'
gem 'carrierwave', '~> 3'
gem "ruby-vips"
gem 'file_validators'
gem 'fastimage'

# Miscellanea
# gem 'staccato' # server side tracking for Google Analytics
gem 'tilt', '~> 2.0', '>= 2.0.10'
gem 'rinku' # linkify urls & emails in entries

# Assets
gem 'sprockets-rails' # no longer a dependency of `rails` since 8.0
gem 'autoprefixer-rails'
# gem 'haml_assets'
gem 'i18n-js'
gem 'jquery-rails'
gem 'sassc-rails'
gem 'uglifier'

# Sidekiq 8 needs Rack 3.2+, connection_pool 3 and Redis 7+ (Railway runs Redis 8).
gem "rack", "~> 3.2"
gem "sidekiq", "~> 8.1"
gem "sidekiq-cron", "~> 2.4"
gem "connection_pool", "~> 3.0"
gem "redis"
gem "sentry-ruby"
gem "sentry-rails"
gem "sentry-sidekiq"
gem "rack-attack", ">= 6.7" # Request blocking & throttling
gem "cloudflare-rails", "~> 8.1"
gem "stripe"
gem "stripe_event"
gem "reverse_markdown" # text export conversion html->txt
gem "redcarpet" # markdown rendering

group :development, :test do
  # Loads .env in development and test. Does not override variables already set
  # in the environment. Compatible with a 1Password Environments mount at .env.
  gem "dotenv-rails", "~> 3.1"

  gem "byebug", platforms: [:mri, :mingw, :x64_mingw] # Call "byebug" anywhere in the code to stop execution and get a debugger console
  gem 'delorean'
  gem 'factory_bot_rails'
  gem 'faker'
  gem "rspec-rails", "~> 8.0"
  gem 'listen'

  # Linters. Run in CI by .github/workflows/rubocop.yml and brakeman.yml.
  gem "brakeman", require: false
  gem "rubocop", require: false
end

group :development do
  gem 'awesome_print'
  gem 'better_errors'
  gem 'binding_of_caller'
  gem 'bullet'

  # USE_SERVER=puma bundle exec derailed exec perf:mem
  # USE_SERVER=puma bundle exec derailed exec perf:mem_over_time
  gem 'derailed_benchmarks'
  gem 'stackprof'
end

group :test do
  gem 'capybara'
  gem 'database_cleaner-active_record'
  gem 'email_spec', require: false
  gem "rspec-retry"                       # Automatically retry failed tests that timeout
  gem "selenium-webdriver", ">= 4.20"  # 4.11+ has built-in Selenium Manager for driver downloads
  gem 'simplecov', require: false
  gem 'webmock', require: false
end

gem 'rack-timeout', '~> 0.7'

gem "mcp", "~> 0.23.0"
gem "doorkeeper", "~> 5.9"
gem "jwt", "~> 3.2" # verifies Cloudflare Access tokens (CloudflareAccess)
gem "web-push", "~> 3.1" # the daily reminder on Android (PushReminder)

gem "rack-cors", "~> 2.0", group: :development
