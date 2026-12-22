ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

Rack::Attack.enabled = false

# Passwords that meet PasswordPolicy, for tests that set one. The fixtures'
# "password123" is a stored digest from before the policy, which signs in but
# could never be chosen now.
GOOD_PASSWORD = "Tr0mbone^Glacier^Mild"
OTHER_GOOD_PASSWORD = "Velvet#Kettle7Orbit!"

# Vite tag helpers are stubbed to no-ops by default so most tests can render layouts without
# depending on a built Vite manifest. System tests that need to exercise the real Svelte app
# can toggle this off by setting ViteStub.enabled = false (see test/system/dashboard_test.rb).
module ViteStub
  class << self
    attr_accessor :enabled
  end
  self.enabled = true
end

module ViteRails::TagHelpers
  %i[vite_client_tag vite_javascript_tag vite_typescript_tag vite_stylesheet_tag vite_image_tag].each do |m|
    original = instance_method(m)
    define_method(m) do |*args, **kwargs, &block|
      next "".html_safe if ViteStub.enabled
      original.bind(self).call(*args, **kwargs, &block)
    end
  end

  %i[vite_asset_path vite_asset_url].each do |m|
    original = instance_method(m)
    define_method(m) do |*args, **kwargs, &block|
      next "" if ViteStub.enabled
      original.bind(self).call(*args, **kwargs, &block)
    end
  end
end

module ActiveSupport
  class TestCase
    parallelize(workers: :number_of_processors)

    fixtures :all
  end
end

module SignInHelpers
  def sign_in_as(user, password: "password123")
    post session_url, params: { email_address: user.email_address, password: password }
  end

  def sign_in_via_cookie(user)
    session = user.sessions.create!(user_agent: "Rails Testing", ip_address: "127.0.0.1")
    cookies.signed[:session_id] = session.id
    session
  end
end

# Flips Rails.application.config.x.mail_enabled on for the duration of the
# block. Used by tests that exercise the activation / password-reset paths
# that send email — by default this repo runs with mail disabled.
module MailToggleHelpers
  def with_mail_enabled
    original = Rails.application.config.x.mail_enabled
    Rails.application.config.x.mail_enabled = true
    yield
  ensure
    Rails.application.config.x.mail_enabled = original
  end

  # Mail is on, but every attempt to send some fails.
  def failing_mail_server
    down = Class.new { def initialize(*) = nil; def deliver!(*) = raise(Net::OpenTimeout, "execution expired") }
    ActionMailer::Base.add_delivery_method :down, down
    original = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :down
    with_mail_enabled { yield }
  ensure
    ActionMailer::Base.delivery_method = original
  end

  # MFA_ENABLED for the block (User::Mfa); off by default, as in the app.
  def with_mfa_enabled
    original = Rails.application.config.x.mfa_enabled
    Rails.application.config.x.mfa_enabled = true
    yield
  ensure
    Rails.application.config.x.mfa_enabled = original
  end

  # Set up an authenticator for +user+ directly; returns [secret, recovery codes].
  def enroll_mfa(user)
    secret = User.new_otp_secret
    [ secret, user.enroll_mfa(secret, ROTP::TOTP.new(secret).now) ]
  end
end

# Turns per-project S3 on for the block: a bucket, a role and a region, which is
# what ProjectS3.configured? asks for. Nothing reaches AWS — STS and S3 are
# stubbed through Aws.config. `assume_role` may be a Proc to capture what was
# asked for, and `s3` holds stubs for the S3 calls the test expects.
module ProjectS3Helpers
  S3_TEST_BUCKET = "test-project-data"
  S3_TEST_ROLE = "arn:aws:iam::000000000000:role/test-project-data"

  def with_project_s3(assume_role: nil, s3: {})
    x = Rails.application.config.x
    saved = [ x.s3_bucket, x.s3_role_arn, ENV["AWS_REGION"], Aws.config[:sts], Aws.config[:s3] ]
    x.s3_bucket = S3_TEST_BUCKET
    x.s3_role_arn = S3_TEST_ROLE
    ENV["AWS_REGION"] = "us-east-1"
    Aws.config[:sts] = { stub_responses: { assume_role: assume_role || ProjectS3Helpers.stub_credentials } }
    Aws.config[:s3] = { stub_responses: s3 }
    yield
  ensure
    x.s3_bucket, x.s3_role_arn, region, sts, s3_config = saved
    region.nil? ? ENV.delete("AWS_REGION") : ENV["AWS_REGION"] = region
    sts.nil? ? Aws.config.delete(:sts) : Aws.config[:sts] = sts
    s3_config.nil? ? Aws.config.delete(:s3) : Aws.config[:s3] = s3_config
  end

  def self.stub_credentials
    { credentials: { access_key_id: "ASIATEST", secret_access_key: "the-secret-key", session_token: "token",
                     expiration: Time.utc(2030, 1, 1) } }
  end
end

class ActionDispatch::IntegrationTest
  include SignInHelpers
  include MailToggleHelpers
  include ProjectS3Helpers
end
