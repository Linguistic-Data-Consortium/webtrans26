require "test_helper"

# Uploading many short files asks for a link apiece, which the general limit of
# 60 requests a minute would refuse partway through. Rack::Attack is off for
# every other test (config/initializers/rack_attack.rb).
class S3LinksThrottleTest < ActionDispatch::IntegrationTest
  setup do
    @store = Rack::Attack.cache.store
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
    Rack::Attack.enabled = true
  end

  teardown do
    Rack::Attack.enabled = false
    Rack::Attack.cache.store = @store
  end

  def ask
    post "/s3_links/upload", as: :json
    response.status
  end

  test "links don't use up the page's requests, and have a limit of their own" do
    freeze_time do
      assert_equal [ 401 ], Array.new(300) { ask }.uniq # signed out, but let through to be told so
      assert_equal 429, ask

      get new_session_url
      assert_response :success
    end
  end
end
