require "test_helper"

# The recorder page. Everything it does happens in the browser, so what a Rails
# test can establish is narrow but worth having: that the page is reachable
# only when signed in, that it actually loads the code that does the work, and
# that nothing server-side was added to receive audio — which is the whole
# point of the feature.
class AudioRecorderTest < ActionDispatch::IntegrationTest
  setup { @user = users(:alice) }

  test "a signed-out visitor is sent to sign in" do
    get audio_recorder_path
    assert_response :redirect
    assert_redirected_to new_session_path
  end

  test "it renders for a signed-in user" do
    sign_in_as @user
    get audio_recorder_path
    assert_response :success
    assert_match(/Recorder/, response.body)
  end

  test "the page carries the div the component mounts into" do
    sign_in_as @user
    get audio_recorder_path
    # haml writes single quotes; match either rather than the one it happens
    # to emit today.
    assert_match(/id=['"]audio_recorder['"]/, response.body)
  end

  # The chain from view to component, asserted off the files rather than the
  # response: vite tags render as nothing in the test environment — the
  # layout's own does too — so a rendered page proves nothing about them here.
  # What can go wrong is a renamed entrypoint, and that these catch.
  test "the view asks for an entrypoint that exists and mounts the component" do
    view = Rails.root.join("app/views/audio_recorder/show.html.haml").read
    assert_match(/vite_javascript_tag ['"]audio_recorder['"]/, view)

    entry = Rails.root.join("app/javascript/entrypoints/audio_recorder.js")
    assert entry.exist?, "the view names this entrypoint"
    assert_match(/audio_recorder\.svelte/, entry.read, "the entrypoint should mount the component")

    assert Rails.root.join("app/javascript/components/audio_recorder.svelte").exist?
  end

  # The worklet is fetched from the page's own origin at runtime. If it is not
  # in public/ the recorder starts and then fails at addModule, which is a
  # console error and nothing visible.
  test "the audio worklet is actually served" do
    assert File.exist?(Rails.root.join("public", "recording_processor.js")),
           "public/recording_processor.js is what audioWorklet.addModule asks for"
  end

  # script-src 'self' is what lets the worklet load. Asserted on the rendered
  # header rather than on the initializer, because a policy is only as good as
  # what reaches the browser.
  test "the page's CSP allows a same-origin worklet" do
    sign_in_as @user
    get audio_recorder_path
    csp = response.headers["Content-Security-Policy"].to_s
    assert_match(/script-src[^;]*'self'/, csp)
  end

  # The component is embedded in the upload task as well, where it uploads, so
  # the promise about where audio goes cannot live inside it -- the two pages
  # need opposite wording. It lives in this view, and this is what checks that
  # it is still here and still in the view rather than the component.
  test "the standalone page, and not the component, promises the audio stays local" do
    sign_in_as @user
    get audio_recorder_path
    assert_match(/Nothing is uploaded/i, response.body)

    component = Rails.root.join("app/javascript/components/audio_recorder.svelte").read
    assert_no_match(/Nothing is uploaded/i, component,
                    "the component is also embedded where it uploads; this claim belongs to the page")
  end

  # The feature is "saves locally". If an upload route ever appears alongside
  # it, that is a change of kind and should not pass unnoticed.
  test "no server endpoint exists to receive a recording" do
    routes = Rails.application.routes.routes.map { |r| r.path.spec.to_s }
    assert_not_includes routes, "/audio_recorder(.:format)POST"
    posts = Rails.application.routes.routes.select { |r|
      r.verb == "POST" && r.path.spec.to_s.include?("audio_recorder")
    }
    assert_empty posts, "the recorder saves to the user's disk; nothing posts audio here"
  end
end
