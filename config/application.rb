require_relative "boot"

# rails/all minus Action Cable: nothing here uses WebSockets (the one channel
# served a tutorial that has been removed), so /cable isn't mounted at all.
require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_mailbox/engine"
require "action_text/engine"
require "action_view/railtie"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Webtrans26
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
    config.active_record.default_column_serializer = YAML

    # Nothing here makes image variants, so there's no image_processing gem, and
    # Active Storage needn't warn at every boot that it's missing.
    config.active_storage.variant_processor = :disabled

    # Enable Rack::Attack middleware for rate limiting
    config.middleware.use Rack::Attack

    # Outbound email is opt-in: by default this repo has no SMTP configured.
    # Without it, password resets aren't offered and an invitation link is
    # copied and sent by whoever made it; with it, the app can email it too.
    config.x.mail_enabled = ENV["MAIL_ENABLED"] == "true"

    # Password policy (PasswordPolicy, User#password_expired?). A chosen
    # password must be changed after PASSWORD_MAX_AGE_DAYS, and may not repeat
    # any earlier one; PASSWORD_HISTORY, when set, limits that to the last N.
    config.x.password_max_age_days = Integer(ENV.fetch("PASSWORD_MAX_AGE_DAYS", "90"))
    config.x.password_history = ENV["PASSWORD_HISTORY"].presence&.then { |n| Integer(n) }

    # Two-step sign-in with an authenticator app (User::Mfa), for every user
    # when on. Off unless MFA_ENABLED=true. MFA_ISSUER is the name the
    # authenticator app shows beside the code.
    config.x.mfa_enabled = ENV["MFA_ENABLED"] == "true"
    config.x.mfa_issuer = ENV.fetch("MFA_ISSUER", "Webtrans")

    # A session unused this long ends, and the browser clears the screen at the
    # same mark (Authentication, idle_lock.js): the session timeout and the
    # screen lock are one setting.
    config.x.session_idle_minutes = Float(ENV.fetch("SESSION_IDLE_MINUTES", "30"))

    # Accounts nobody has signed in to or used for this many days are disabled
    # (User#inactive_too_long?, DisableInactiveAccountsJob).
    config.x.inactive_account_days = Integer(ENV.fetch("INACTIVE_ACCOUNT_DAYS", "180"))

    # Set by bin/repl and the transcription REPL/auto harnesses. When on, the
    # front end suppresses the training guide popup so the scripted runs aren't
    # blocked by it (see app/javascript/lib/transcription_guide.svelte).
    config.x.transcription_repl = ENV["TRANSCRIPTION_REPL"] == "1"
    # The hosted speech activity detection service. Empty rather than LDC's own:
    # this app is the public release, and an unconfigured instance must not send
    # a stranger's audio to a host they have never heard of.
    config.x.hlt_endpoint = ENV.fetch("HLT_ENDPOINT", "")

    # The annotation guidelines document, opened by `h` then `5` in the tool.
    # Unset means this instance has none, and the dialog says so rather than
    # opening a blank window. See lib/ldcjs/service_config.js.
    config.x.guidelines_url = ENV.fetch("GUIDELINES_URL", "")

    # Sites besides the project bucket that kits' audio may come from, for kits
    # whose source is an http(s) address. The browser refuses any other
    # (AudioSources).
    config.x.audio_hosts = ENV.fetch("AUDIO_HOSTS", "").split(",").map(&:strip).reject(&:empty?)

    # Per-project S3 access (aws/s3_project_prefixes.md): one bucket, and one
    # role the server assumes on a user's behalf with a session policy narrowed
    # to one project. Both empty means the mechanism is off, and this instance
    # can't play s3:// sources; the gate is ProjectS3.configured?, which also
    # wants a region.
    config.x.s3_bucket   = ENV.fetch("S3_BUCKET", "")
    config.x.s3_role_arn = ENV.fetch("S3_ROLE_ARN", "")

  end
end
