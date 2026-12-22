require "test_helper"

# Where the hosted speech service is reaches the client through a meta tag, the
# same channel getp.js uses for the CSRF token. A layout that silently stopped
# rendering it would look like an instance that hasn't configured one.
class ServiceConfigMetaTest < ActionDispatch::IntegrationTest
  test "the layout renders the configured endpoint" do
    saved = Rails.application.config.x.hlt_endpoint
    Rails.application.config.x.hlt_endpoint = "https://sad.example.org"
    get new_session_url

    assert_select "meta[name=?][content=?]", "hlt-endpoint", "https://sad.example.org"
  ensure
    Rails.application.config.x.hlt_endpoint = saved
  end

  # This app is the public release: an unconfigured instance must not fall back
  # to LDC's own service, so no default here names a host that would receive a
  # stranger's audio.
  test "nothing is configured by default" do
    assert_equal "", Rails.application.config.x.hlt_endpoint
  end
end
