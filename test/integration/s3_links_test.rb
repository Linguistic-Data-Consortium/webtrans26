require "test_helper"

# Per-project S3 (aws/s3_project_prefixes.md): the links S3LinksController hands
# out, and everything that hangs off the same gate. STS and S3 are stubbed
# (with_project_s3); what is checked is who is given a link, to what, what the
# app asks AWS for, and what it tells the browser.
class S3LinksTest < ActionDispatch::IntegrationTest
  setup do
    @alice = users(:alice)
    @bob = users(:bob)
    @charlie = users(:charlie)
    @alpha = projects(:alpha)
  end

  def s3_kit(task: tasks(:alpha_task_one), holder: @bob, source: "s3://foo/bar/take1.wav")
    Kit.create!(task_id: task.id, kit_type_id: task.kit_type_id, state: "assigned", user_id: holder.id,
                uid: "s3-kit-#{SecureRandom.hex(3)}", source_uid: source, source: { uid: source })
  end

  def ask_audio(kit, source: "s3://foo/bar/take1.wav", **more)
    post "/s3_links/audio", params: { kit_uid: kit.uid, source: source, **more }, as: :json
  end

  def ask_upload(kit, name:, folder: "", size: 1000)
    post "/s3_links/upload", params: { kit_uid: kit.uid, folder: folder, name: name, size: size }, as: :json
  end

  # The link just given: where it points, and what was signed.
  def link
    url, query = response.parsed_body["url"].split("?", 2)
    [ url, Rack::Utils.parse_query(query) ]
  end

  # ── the gate ───────────────────────────────────────────────────────────────

  # Rendered rather than asserted on the helper: a meta tag is only as good as
  # the layout that emits it.
  test "with nothing configured the page says it is off" do
    get new_session_url
    assert_select "meta[name=?][content=?]", "project-s3-available", "false"
  end

  test "configured, the page says it is on" do
    with_project_s3 do
      get new_session_url
      assert_select "meta[name=?][content=?]", "project-s3-available", "true"
    end
  end

  test "off, asking for a link answers with a parseable error, not a 500" do
    sign_in_as @bob
    ask_audio s3_kit

    assert_response :service_unavailable
    assert_equal "Per-project S3 is not configured on this server", response.parsed_body["error"]
  end

  test "it wants a region as well as a bucket and a role" do
    with_project_s3 do
      region = ENV.delete("AWS_REGION")
      saved = Aws.config.delete(:region)
      begin
        sign_in_as @bob
        ask_audio s3_kit
        assert_response :service_unavailable
      ensure
        ENV["AWS_REGION"] = region
        Aws.config[:region] = saved if saved
      end
    end
  end

  # ── reading ────────────────────────────────────────────────────────────────

  test "a kit's holder gets a link to its audio, and no credentials" do
    asked = nil
    kit = s3_kit
    with_project_s3(assume_role: ->(ctx) { asked = ctx.params; ProjectS3Helpers.stub_credentials }) do
      sign_in_as @bob
      # The bucket, the role and the project come from config and the database,
      # whatever the browser sends.
      ask_audio kit, bucket: "elsewhere", role_arn: "arn:aws:iam::1:role/x", project_id: 999

      assert_response :success
      assert_equal %w[ expires_at url ], response.parsed_body.keys.sort
      assert_not_includes response.body, "the-secret-key"

      url, query = link
      assert_equal "https://test-project-data.s3.amazonaws.com/#{@alpha.id}/foo/bar/take1.wav", url
      assert_equal "3600", query["X-Amz-Expires"]
      assert_in_delta 1.hour.from_now, Time.iso8601(response.parsed_body["expires_at"]), 5

      assert_equal ProjectS3Helpers::S3_TEST_ROLE, asked[:role_arn]
      assert_equal "u#{@bob.id}", asked[:role_session_name]
      assert_equal 3600, asked[:duration_seconds]
      policy = JSON.parse(asked[:policy])["Statement"]
      assert_equal [ [ "s3:GetObject" ] ], policy.map { |s| s["Action"] }
      assert_equal [ "arn:aws:s3:::test-project-data/#{@alpha.id}/*" ], policy.map { |s| s["Resource"] }
    end
  end

  test "a file the kit doesn't have is refused, though it's in the same project" do
    kit = s3_kit
    with_project_s3(assume_role: ->(_) { flunk "AWS was asked anyway" }) do
      sign_in_as @bob
      [ "s3://foo/bar/take2.wav", "s3://foo/bar/", "s3://foo/bar/../bar/take1.wav", "foo/bar/take1.wav",
        "https://example.org/a.wav", "", nil, [ "s3://foo/bar/take1.wav" ] ].each do |source|
        ask_audio kit, source: source
        assert_response :forbidden, "gave a link for #{source.inspect}"
      end
    end
  end

  test "someone who can't read the kit gets no link to its audio" do
    kit = s3_kit(holder: @alice)
    with_project_s3(assume_role: ->(_) { flunk "AWS was asked anyway" }) do
      sign_in_as @bob # a member of the project and the task, but it isn't his kit
      ask_audio kit
      assert_response :forbidden

      ask_audio Kit.new(uid: "no-such-kit")
      assert_response :forbidden
    end
  end

  test "reading the kit isn't enough without project membership, for an administrator either" do
    kit = s3_kit
    with_project_s3(assume_role: ->(_) { flunk "AWS was asked anyway" }) do
      sign_in_as users(:admin)
      ask_audio kit

      assert_response :forbidden
      assert_match(/not a member of this kit's project/, response.parsed_body["error"])
    end
  end

  # A source can be a small JSON file naming the audio and a transcript.
  test "a wrapper brings the files it names, and only those" do
    wrapper = { wav: "s3://foo/take1.wav", tsv: "s3://foo/take1.tsv", channels: [ "s3://foo/a.wav" ],
                note: "s3://foo/unrelated.wav" }
    kit = s3_kit(source: "s3://foo/wrapper.json")
    asked = []
    with_project_s3(s3: { get_object: ->(ctx) { asked << ctx.params[:key]; { body: wrapper.to_json } } }) do
      sign_in_as @bob
      ask_audio kit, source: "s3://foo/wrapper.json"
      assert_response :success
      assert_empty asked, "its own source needn't be read to be recognised"

      %w[ s3://foo/take1.wav s3://foo/take1.tsv s3://foo/a.wav ].each do |source|
        ask_audio kit, source: source
        assert_response :success, "refused #{source}"
        assert_equal "https://test-project-data.s3.amazonaws.com/#{@alpha.id}/#{source.delete_prefix("s3://")}", link.first
      end
      assert_equal [ "#{@alpha.id}/foo/wrapper.json" ], asked.uniq

      %w[ s3://foo/unrelated.wav s3://foo/other.wav ].each do |source|
        ask_audio kit, source: source
        assert_response :forbidden, "gave a link for #{source}"
      end
    end
  end

  test "a wrapper that is missing, or isn't JSON, is reported as that" do
    kit = s3_kit(source: "s3://foo/wrapper.json")
    sign_in_as @bob
    with_project_s3(s3: { get_object: "NoSuchKey" }) do
      ask_audio kit, source: "s3://foo/take1.wav"
      assert_response :not_found
      assert_match(/isn't in the project's S3 area/, response.parsed_body["error"])
    end
    with_project_s3(s3: { get_object: { body: "RIFF" } }) do
      ask_audio kit, source: "s3://foo/take1.wav"
      assert_response :unprocessable_entity
    end
  end

  test "describe says what the file is" do
    kit = s3_kit(source: "s3://foo/recording")
    with_project_s3(s3: { head_object: { content_type: "audio/wav", metadata: { "uid" => "abc" } } }) do
      sign_in_as @bob
      ask_audio kit, source: "s3://foo/recording", describe: true

      assert_equal [ "audio/wav", "abc" ], response.parsed_body.values_at("content_type", "uid")
      assert response.parsed_body["url"]
    end
  end

  # ── writing ────────────────────────────────────────────────────────────────

  test "a member of the upload task gets a link that writes one file, where the server says" do
    @alpha.update!(s3_upload_task: tasks(:alpha_task_one))
    kit = s3_kit
    asked = nil
    with_project_s3(assume_role: ->(ctx) { asked = ctx.params; ProjectS3Helpers.stub_credentials },
                    s3: { list_objects_v2: { contents: [] } }) do
      sign_in_as @bob
      ask_upload kit, folder: " /interviews//2026/ ", name: "C:\\x\\录音 1.wav"

      assert_response :success
      body = response.parsed_body
      assert_equal "interviews/2026/录音 1.wav", body["path"]
      assert_equal "#{@alpha.id}/interviews/2026/录音 1.wav", body["key"]
      assert_equal "no", body["exists"]
      assert_not_includes response.body, "the-secret-key"

      url, query = link
      assert_equal "/#{@alpha.id}/interviews/2026/录音 1.wav", CGI.unescape(URI(url).path)
      assert_equal "900", query["X-Amz-Expires"]

      actions = JSON.parse(asked[:policy])["Statement"].flat_map { |s| s["Action"] }
      assert_equal %w[ s3:PutObject s3:ListBucket ], actions
    end
  end

  test "it says when a file is there already, going by the whole name" do
    @alpha.update!(s3_upload_task: tasks(:alpha_task_one))
    kit = s3_kit
    sign_in_as @bob
    { "a.wav" => "yes", "a.wav.bak" => "no" }.each do |there, expected|
      with_project_s3(s3: { list_objects_v2: { contents: [ { key: "#{@alpha.id}/#{there}" } ] } }) do
        ask_upload kit, name: "a.wav"
        assert_equal expected, response.parsed_body["exists"]
      end
    end
    with_project_s3(s3: { list_objects_v2: "AccessDenied" }) do
      ask_upload kit, name: "a.wav"
      assert_response :success, "not knowing is no reason to refuse the upload"
      assert_equal "unknown", response.parsed_body["exists"]
    end
  end

  test "nobody else may upload: not the project's owner, not through someone else's kit" do
    @alpha.update!(s3_upload_task: tasks(:alpha_task_two)) # neither alice nor bob is in it
    with_project_s3(assume_role: ->(_) { flunk "AWS was asked anyway" }) do
      sign_in_as @bob
      ask_upload s3_kit, name: "a.wav"
      assert_response :forbidden

      sign_in_as @alice
      ask_upload s3_kit(holder: @alice), name: "a.wav"
      assert_response :forbidden

      @alpha.update!(s3_upload_task: tasks(:alpha_task_one))
      ask_upload s3_kit(holder: @bob), name: "a.wav"
      assert_response :forbidden
    end
  end

  test "a name or folder that can't be used is refused" do
    @alpha.update!(s3_upload_task: tasks(:alpha_task_one))
    kit = s3_kit
    with_project_s3(assume_role: ->(_) { flunk "AWS was asked anyway" }) do
      sign_in_as @bob
      [ [ "../#{projects(:beta).id}", "a.wav" ], [ "a/../b", "a.wav" ], [ "/", "a.wav" ], [ "", ".." ], [ "", "" ],
        [ "", "a\u0000.wav" ], [ "", "#{"a" * 1001}.wav" ] ].each do |folder, name|
        ask_upload kit, folder: folder, name: name
        assert_response :unprocessable_entity, "accepted #{[ folder, name ].inspect}"
      end
    end
  end

  test "only audio, transcripts and JSON, and not over 5 GB" do
    @alpha.update!(s3_upload_task: tasks(:alpha_task_one))
    kit = s3_kit
    sign_in_as @bob
    with_project_s3(s3: { list_objects_v2: { contents: [] } }) do
      %w[ a.wav A.WAV b.flac c.sph d.json e.tsv f.TextGrid g.eaf two.dots.mp3 ].each do |name|
        ask_upload kit, name: name
        assert_response :success, "refused #{name}"
      end
      ask_upload kit, name: "a.wav", size: 5.gigabytes
      assert_response :success
    end
    with_project_s3(assume_role: ->(_) { flunk "AWS was asked anyway" }) do
      { "a.exe" => /not \.exe/, "a.html" => /not \.html/, "a.zip" => /not \.zip/, "a.wav.sh" => /not \.sh/, "a" => /no extension/,
        ".wav" => /no extension/, "wav" => /no extension/ }.each do |name, why|
        ask_upload kit, name: name
        assert_response :unprocessable_entity, "accepted #{name}"
        assert_match why, response.parsed_body["error"]
      end
      { 5.gigabytes + 1 => /too big: the most is 5 GB/, nil => /size/, -1 => /size/, "lots" => /size/ }.each do |size, why|
        ask_upload kit, name: "a.wav", size: size
        assert_response :unprocessable_entity, "accepted a size of #{size.inspect}"
        assert_match why, response.parsed_body["error"]
      end
    end
  end

  # ── when it can't ──────────────────────────────────────────────────────────

  test "an AWS failure is reported, not raised, and the reason is logged" do
    kit = s3_kit
    sign_in_as @bob
    [ "AccessDenied", Aws::Errors::MissingCredentialsError.new ].each do |failure|
      with_project_s3(assume_role: failure) do
        ask_audio kit
        assert_response :bad_gateway
        assert_equal "Could not get a link to S3", response.parsed_body["error"]
      end
    end
  end

  test "signed out, there are no links" do
    with_project_s3 do
      ask_audio s3_kit
      assert_response :unauthorized # signed-out JSON gets a 401, not a redirect to the HTML form
    end
  end

  test "nothing hands the browser credentials any more" do
    sign_in_as @bob
    with_project_s3 do
      %w[ /s3_session /token /jwts ].each do |path|
        post path, as: :json
        assert_response :not_found
      end
    end
  end

  # ── designating the upload task ────────────────────────────────────────────

  test "the owner sets the upload task, and the project says which it is" do
    task = tasks(:alpha_task_one)
    sign_in_as @alice
    patch "/projects/#{@alpha.id}", params: { s3_upload_task_id: task.id }, as: :json

    assert_equal task.id, @alpha.reload.s3_upload_task_id
    get "/projects/#{@alpha.id}", as: :json
    body = response.parsed_body
    assert_equal task.id, body["s3_upload_task_id"]
    assert_equal "yes", body["tasks"].find { |t| t["id"] == task.id }["upload"]
  end

  test "a member who isn't the owner can't set it" do
    sign_in_as @bob
    patch "/projects/#{@alpha.id}", params: { s3_upload_task_id: tasks(:alpha_task_one).id }, as: :json

    assert_nil @alpha.reload.s3_upload_task_id
  end

  test "a task from another project is refused" do
    sign_in_as @alice
    patch "/projects/#{@alpha.id}", params: { s3_upload_task_id: tasks(:beta_task_one).id }, as: :json

    assert_nil @alpha.reload.s3_upload_task_id
    assert_match(/must be a task in this project/, response.parsed_body["error"].join)
  end

  # ── the work page ──────────────────────────────────────────────────────────

  def read_only(kit)
    get "/workflows/#{workflows(:orderly).id}/read_only/#{kit.uid}"
  end

  def work_data
    json = response.body[/window\.ldc_work_work = (\{.*?\});$/, 1]
    assert json, "the page carries no ldc_work_work"
    JSON.parse(json)
  end

  test "off, the work page carries no project context and the manifest is as before" do
    kit = s3_kit
    sign_in_as @bob
    read_only kit

    assert_response :success
    data = work_data
    assert_not data.key?("s3_project")
    assert_equal({ "s3://foo/bar/take1.wav" => "s3://foo/bar/take1.wav" }, data["manifest"]["urls"])
  end

  test "on, the work page says which kit to ask for, and leaves the source alone" do
    kit = s3_kit
    with_project_s3 do
      sign_in_as @bob
      read_only kit

      assert_response :success
      data = work_data
      assert_equal({ "kit_uid" => kit.uid, "project_id" => @alpha.id }, data["s3_project"])
      # The page is given names, never links: those are asked for.
      assert_equal({ "s3://foo/bar/take1.wav" => "s3://foo/bar/take1.wav" }, data["manifest"]["urls"])
    end
  end

  test "on, a holder who isn't in the kit's project is told so rather than shown a page that 403s" do
    kit = s3_kit
    project_users(:bob_on_alpha).destroy!
    with_project_s3 do
      sign_in_as @bob
      read_only kit

      assert_redirected_to root_path
      assert_match(/not a member of this kit's project/, flash[:error])
    end
  end

  test "off, the same holder still sees the page" do
    kit = s3_kit
    project_users(:bob_on_alpha).destroy!
    sign_in_as @bob
    read_only kit

    assert_response :success
  end

  test "on, a kit whose task has no project is refused with a reason" do
    kit = s3_kit
    tasks(:alpha_task_one).update_column(:project_id, nil)
    with_project_s3 do
      sign_in_as @bob
      read_only kit

      assert_redirected_to root_path
      assert_match(/belongs to no project/, flash[:error])
    end
  end

  test "on, a kit with an http source is not affected" do
    kit = s3_kit
    kit.update!(source_uid: "https://example.org/a.wav", source: { uid: "https://example.org/a.wav" })
    project_users(:bob_on_alpha).destroy!
    with_project_s3 do
      sign_in_as @bob
      read_only kit

      assert_response :success
    end
  end
end
