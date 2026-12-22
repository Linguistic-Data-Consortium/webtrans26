source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.1"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use sqlite3 as the database for Active Record
gem "sqlite3", ">= 2.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
gem "bcrypt", "~> 3.1.7"

# Rack middleware for blocking & throttling abusive requests
gem "rack-attack"

# Security headers for Rails applications
gem "secure_headers"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem "solid_cache"
gem "solid_queue"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
# gem "image_processing", "~> 1.2"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Audits gems for known security defects (see config/bundler-audit.yml).
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
end

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "selenium-webdriver"
end

# Pinned to match the working pair: vite_rails 3.0.x + vite_ruby 3.9.x
# accepts vite-plugin-ruby ^5.1.0 in package.json. vite_ruby 3.10+ enforces
# a stricter compatibility check that rejects the v5 plugin.
#
# The check reads the range as written in package.json, not the installed
# version, so it has to stay "^5.1.0". `bun update` rewrites it to the version
# it installed ("^5.2.6"), and then the app refuses to boot ("vite-plugin-ruby@^5.2.6
# might not be compatible with vite_ruby-3.9.2"). Put it back after updating;
# any 5.x still installs.
#
# vite_ruby 3.9 also holds rack-proxy below 1.0.3, which bundler-audit reports
# (GHSA-42qh-8mx8-7wqm). It passes requests on to Vite's dev server, and is only
# loaded in development and test.
gem "vite_rails", "= 3.0.20"
gem "vite_ruby",  "= 3.9.2"
gem 'haml', '5.1.2'
gem 'jquery-rails-cdn', '1.1.2'
gem 'paper_trail'#, '12.2.0'
gem "aws-sdk-rails", '~> 5'
gem "aws-sdk-s3", '~> 1'
# Markdown renderer for the in-app documentation viewer (same `.md` files
# are also browsable directly on GitHub).
gem "redcarpet"
gem 'sequel'
gem 'pg', '1.5.9'
gem "recaptcha"
gem 'csv'

gem "rotp", "~> 6.4"
gem "rqrcode", "~> 3.2"
