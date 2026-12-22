require "test_helper"
require "capybara/rails"
require "selenium-webdriver"

# Selenium Manager and DriverFinder both prefer chromedriver found on PATH, which may be an
# outdated Homebrew install. We invoke selenium-manager with PATH scrubbed of Homebrew/local bin
# dirs so it is forced to use its own cached, version-matched driver.
def resolve_managed_chromedriver
  platform_dir = case RUBY_PLATFORM
                 when /darwin/ then "macos"
                 when /mingw|mswin/ then "windows"
                 else "linux"
                 end
  suffix = platform_dir == "windows" ? ".exe" : ""
  sm_bin = File.join(Gem.loaded_specs["selenium-webdriver"].full_gem_path, "bin", platform_dir, "selenium-manager#{suffix}")

  scrubbed_path = ENV["PATH"].to_s.split(File::PATH_SEPARATOR)
                                   .reject { |d| d =~ %r{/(homebrew|usr/local)/bin\z} }
                                   .join(File::PATH_SEPARATOR)

  output = IO.popen({ "PATH" => scrubbed_path }, [sm_bin, "--browser", "chrome", "--output", "json"], err: File::NULL, &:read)
  path = JSON.parse(output).dig("result", "driver_path")
  path if path && !path.empty?
rescue StandardError
  nil
end

# Between tests Capybara clears the browser with Storage.clearDataForOrigin and
# the origin "*". Chrome 158 stopped accepting that ("* is not a valid URL"), so
# every test errored in teardown whatever it had checked. Clear the same things
# by name instead: all cookies, and the test server's own storage, which is the
# only origin these tests keep any in. Drop this once Capybara does.
module ClearStorageByOrigin
  private

  def execute_cdp(cmd, params = {})
    return super unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"
    super("Network.clearBrowserCookies")
    super(cmd, params.merge(origin: Capybara.current_session.server.base_url))
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend ClearStorageByOrigin

def managed_headless_chrome(app, *arguments)
  options = Selenium::WebDriver::Chrome::Options.new
  arguments.each { |a| options.add_argument(a) }
  options.add_argument("--headless=new")
  options.add_argument("--disable-gpu")
  options.add_argument("--no-sandbox")
  options.add_argument("--window-size=1400,1400")
  options.add_option("goog:loggingPrefs", { "browser" => "ALL" })

  driver_path = resolve_managed_chromedriver
  service = driver_path ? Selenium::WebDriver::Service.chrome(path: driver_path) : Selenium::WebDriver::Service.chrome
  Capybara::Selenium::Driver.new(app, browser: :chrome, options: options, service: service)
end
Capybara.register_driver(:managed_headless_chrome) { |app| managed_headless_chrome(app) }
# For a test that stands up an https server of its own (test/fake_s3.rb).
Capybara.register_driver(:headless_chrome_trusting_test_certificates) do |app|
  managed_headless_chrome(app, "--ignore-certificate-errors")
end

# Capybara's 2-second default is too tight for this suite: it runs 8 headless
# Chromes in parallel on one machine, and the dashboard has to boot a Svelte app
# before most assertions can pass. Under that contention a sign-in redirect or a
# key binding can take longer than 2s, which showed up as tests failing on a page
# they simply hadn't navigated away from yet. Most assertions in these files
# already pass `wait: 5` by hand; this makes that the default.
Capybara.default_max_wait_time = 5

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  include MailToggleHelpers

  driven_by :managed_headless_chrome

  # CSRF is off by default in the test env, but the Svelte dashboard's `getp` helper reads
  # the `<meta name="csrf-token">` tag and crashes if it isn't rendered. Re-enable forgery
  # protection for system tests — Capybara-driven form submissions include the token automatically.
  setup do
    @_allow_forgery_protection_was = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end

  teardown do
    ActionController::Base.allow_forgery_protection = @_allow_forgery_protection_was
  end

  # The CSP is enforced here as in production, and a blocked script usually
  # shows only as a console message, not as a failure. So every page a test
  # visits is also a check that the policy blocked nothing the app needs.
  teardown do
    logs = page.driver.browser.logs.get(:browser) rescue []
    blocked = logs.map(&:message).grep(/Content Security Policy/)
    assert_empty blocked, "the page logged CSP violations"
  end
end
