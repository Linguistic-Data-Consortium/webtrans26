require "test_helper"

# Where the browser may load things from and send them to. If a script that
# shouldn't be running ever were, this is what would still keep it from sending
# what it can read somewhere else — so long as it names particular places.
class CspSourcesTest < ActionDispatch::IntegrationTest
  setup do
    @bob = users(:bob)
    @kit = Kit.create!(task: tasks(:alpha_task_one), kit_type: tasks(:alpha_task_one).kit_type, state: "assigned",
                       user_id: @bob.id, uid: "csp-kit", source_uid: "/a.wav", source: { uid: "/a.wav" })
  end

  def policy
    response.headers["content-security-policy"].split(";").to_h do |directive|
      name, *sources = directive.split
      [ name, sources ]
    end
  end

  def open_kit
    sign_in_as @bob
    get "/workflows/#{workflows(:orderly).id}/read_only/#{@kit.uid}"
    assert_response :success
  end

  # Hosts anyone can have a corner of, and schemes that mean every host.
  def assert_names_places(sources)
    broad = sources.grep(%r{\A(\*|https?:|wss?:)\z|//(\*\.|s3\.)*amazonaws\.com|\*\.s3})
    assert_empty broad, "allows more than particular places"
  end

  test "most pages reach this site and the speech model, and nothing else" do
    sign_in_as @bob
    with_project_s3 { get "/users/#{@bob.id}" }

    assert_response :success
    assert_equal %w[ 'self' https://huggingface.co/onnx-community/ https://*.hf.co ].sort, policy["connect-src"].sort
    assert_equal %w[ 'self' blob: data: ].sort, policy["media-src"].sort
    assert_equal %w[ 'self' data: ].sort, policy["img-src"].sort
  end

  test "the transcription tool's page adds the project bucket, and no other" do
    with_project_s3 { open_kit }

    %w[ connect-src media-src ].each do |directive|
      assert_includes policy[directive], "https://test-project-data.s3.amazonaws.com"
      assert_names_places policy[directive]
    end
  end

  test "what it adds is what the links to the bucket use, wherever it is" do
    region = "eu-west-1"
    with_project_s3 do
      ENV["AWS_REGION"] = region
      @kit.update!(source_uid: "s3://a.wav", source: { uid: "s3://a.wav" })
      open_kit
      allowed = policy["connect-src"].find { |s| s.include?("test-project-data") }
      assert_includes allowed, region

      post "/s3_links/audio", params: { kit_uid: @kit.uid, source: "s3://a.wav" }, as: :json
      link = response.parsed_body["url"]
      assert link.start_with?(allowed), "#{link} isn't under #{allowed}"
    end
  end

  test "without a bucket it adds only the demo recording" do
    open_kit

    assert_equal [ AudioSources::DEMO ], policy["media-src"] - %w[ 'self' blob: data: ]
  end

  test "AUDIO_HOSTS adds other sites, to that page alone" do
    hosts = Rails.application.config.x.audio_hosts
    Rails.application.config.x.audio_hosts = %w[ https://audio.example.org ]
    open_kit
    assert_includes policy["media-src"], "https://audio.example.org"
    assert_includes policy["connect-src"], "https://audio.example.org"

    get "/users/#{@bob.id}"
    assert_not_includes policy["connect-src"], "https://audio.example.org"
  ensure
    Rails.application.config.x.audio_hosts = hosts
  end
end
