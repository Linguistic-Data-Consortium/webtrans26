require "test_helper"

# What the security log says about people using, or trying to use, what is in the
# app: refusals, other people's kits read, transcripts and files taken out, and
# files put in. Sign-ins, roles and the rest are in security_events_test.rb.
class ActivityLogTest < ActionDispatch::IntegrationTest
  setup do
    @bob = users(:bob)     # a member of alpha, and nobody's administrator
    @admin = users(:admin)
    @alpha = projects(:alpha)
    @task = tasks(:alpha_task_one)
    node_classes(:root).tap do |root|
      root.update!(class_def: ClassDef.where(name: "ArcTranscription").first_or_create!)
      @task.kit_type.update!(node_class: root)
    end
    @kit = Kit.create!(task: @task, kit_type: @task.kit_type, state: "done", user_id: users(:alice).id, uid: "alices-kit")
    @kit.create_tree(task_users(:alice_admin_alpha_task_one))
    @kit.save!
  end

  def recorded(event)
    seen = SecurityEvent.where(event: event).pluck(:id)
    yield
    SecurityEvent.where(event: event).where.not(id: seen).order(:id).to_a
  end

  # ── refusals ───────────────────────────────────────────────────────────────

  test "being refused is recorded, whichever way it was said" do
    sign_in_as @bob
    {
      "a 403" => -> { get "/kits/get", params: { uid: @kit.uid, task_user_id: "readonly" }, as: :json },
      "an error in a reply" => -> { post "/task_users", params: { task_id: @task.id, user_id: @bob.id }, as: :json },
      "a page that sends them elsewhere" => -> { get "/security_events" },
      "someone else's work page" => -> { get "/workflows/#{task_users(:alice_admin_alpha_task_one).id}/work/#{@task.workflow_id}" },
      "an edit to someone else's kit" => -> { post "/annotations", as: :json, params: {
        task_user_id: task_users(:alice_admin_alpha_task_one).id, json: { kit_uid: @kit.uid, messages: [] }.to_json } }
    }.each do |how, ask|
      events = recorded("access.refused", &ask)
      assert_equal 1, events.size, how
      assert_equal @bob.id, events.first.user_id, how
      assert_equal [ request.request_method, request.path ], events.first.details.values_at("method", "path"), how
      assert events.first.details["reason"].present?, how
    end
  end

  test "the same refusal over and over is recorded once in a while, and different ones each time" do
    sign_in_as @bob
    events = recorded("access.refused") { 5.times { get "/security_events" } }
    assert_equal 1, events.size

    events = recorded("access.refused") { travel(11.minutes) { get "/security_events" } }
    assert_equal 1, events.size

    events = recorded("access.refused") { [ 1, 2, 3 ].each { |id| get "/kits/#{id}/show", as: :json } }
    assert_equal 3, events.size
  end

  test "being asked to sign in isn't a refusal, and neither is a mistake" do
    assert_empty recorded("access.refused") { get "/security_events" }
    sign_in_as @admin
    assert_empty recorded("access.refused") {
      post "/task_users", params: { task_id: @task.id }, as: :json
      assert_equal "no such user", response.parsed_body["error"]
    }
  end

  # A refusal written without refused() works, and is missing from the log.
  test "every refusal in the controllers goes through refused" do
    says = /permission denied|you must be a |only (a|an|the) \w+ (or an? \w+ )?(manager|admin\w*|owner) can|you're not an admin|don't administer|wrong user/i
    left_out = Dir[Rails.root.join("app/{controllers,helpers}/**/*.rb")].flat_map do |file|
      File.readlines(file).each_with_index.filter_map do |line, i|
        next if line.match?(/^\s*#|refused\(|deny_json|_ERROR = |def refused/)
        "#{File.basename(file)}:#{i + 1} #{line.strip}" if line.match?(says)
      end
    end
    assert_empty left_out
  end

  # ── reading ────────────────────────────────────────────────────────────────

  test "reading someone else's kit is recorded, and your own isn't" do
    read = -> { get "/kits/get", params: { uid: @kit.uid, task_user_id: "readonly" }, as: :json; assert_response :success }
    sign_in_as @admin
    event = recorded("kit.viewed", &read).sole
    assert_equal [ @admin.id, @kit.uid, @task.name, "alice" ], [ event.user_id, *event.details.values_at("kit", "task", "holder") ]

    sign_in_as users(:alice)
    assert_empty recorded("kit.viewed", &read)
  end

  # ── taking out ─────────────────────────────────────────────────────────────

  test "reading all of a task's transcripts is recorded, with what for" do
    sign_in_as @admin
    events = recorded("transcripts.read") do
      get "/kits/all", params: { task_id: @task.id, for: "download" }, as: :json
      get "/kits/all", params: { task_id: @task.id }, as: :json
    end
    assert_equal [ "download", "comparing on screen" ], events.map { |e| e.details["for"] }
    assert_equal [ @task.name, @alpha.name, 1 ], events.first.details.values_at("task", "project", "kits")
  end

  test "a file the page made is recorded, for someone who may download" do
    sign_in_as @admin
    events = recorded("file.downloaded") do
      post "/downloads", params: { what: "transcript", kit_uid: @kit.uid }, as: :json
      assert_response :success
      post "/downloads", params: { what: "kits table", task_id: @task.id }, as: :json
      post "/downloads", params: { what: "anything", task_id: @task.id }, as: :json
      assert_response :unprocessable_entity
    end
    assert_equal [ [ "transcript", @kit.uid ], [ "kits table", nil ] ], events.map { |e| e.details.values_at("what", "kit") }

    sign_in_as @bob
    assert_empty recorded("file.downloaded") { post "/downloads", params: { what: "transcript", kit_uid: @kit.uid }, as: :json }
    assert_response :forbidden
  end

  # ── putting in ─────────────────────────────────────────────────────────────

  test "a link to upload is recorded, with where the file goes" do
    @alpha.update!(s3_upload_task: @task)
    mine = Kit.create!(task: @task, kit_type: @task.kit_type, state: "assigned", user_id: @bob.id, uid: "bobs-kit")
    sign_in_as @bob
    event = recorded("file.upload_link") do
      with_project_s3(s3: { list_objects_v2: { contents: [] } }) do
        post "/s3_links/upload", params: { kit_uid: mine.uid, folder: "interviews", name: "a.wav", size: 10 }, as: :json
      end
    end.sole
    assert_equal [ @alpha.name, "interviews/a.wav", "no" ], event.details.values_at("project", "file", "replaces")
  end
end
