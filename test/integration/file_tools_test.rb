require "test_helper"

# A project's upload and download tasks: OnTheFly tasks whose kit type is in
# the FileUpload or FileDownload namespace (KitType::FILE_TOOLS). Their work
# page opens the file tool instead of the transcription tool, and each upload
# or download is recorded in the user's kit as one group in that namespace.
class FileToolsTest < ActionDispatch::IntegrationTest
  setup do
    KitType.seed_file_tools!
    @alice = users(:alice) # owns alpha
    @bob = users(:bob)     # member of alpha
    @alpha = projects(:alpha)
    @workflow = workflows(:on_the_fly)
  end

  def file_task(kind)
    Task.create!(name: "#{kind}-#{SecureRandom.hex(3)}", project: @alpha, workflow: @workflow,
                 kit_type: KitType.find_by!(name: "File #{kind.capitalize}"), status: "active")
  end

  def join(task, user)
    TaskUser.create!(task: task, user: user, state: "needs_kit")
  end

  def work(tu)
    get "/workflows/#{tu.id}/work/#{@workflow.id}"
    assert_response :success
    json = response.body[/window\.ldc_work_work = (\{.*?\});$/, 1]
    assert json, "the page carries no ldc_work_work"
    JSON.parse(json)
  end

  def record(tu, messages)
    kit = Kit.find_by!(uid: tu.reload.kit_oid)
    post "/annotations", params: { task_user_id: tu.id,
      json: { kit_uid: kit.uid, client_time: 1, messages: messages }.to_json }, as: :json
    assert_response :success
    response.parsed_body
  end

  test "seeding is idempotent and names a tool for each namespace" do
    assert_no_difference [ "KitType.count", "ClassDef.count", "NodeClass.count" ] do
      KitType.seed_file_tools!
    end
    assert_equal "upload", KitType.find_by!(name: "File Upload").file_tool
    assert_equal "download", KitType.find_by!(name: "File Download").file_tool
    assert_nil kit_types(:basic).file_tool
    assert_equal "File.FileUpload:File,Key.FileUpload:Key,Bytes.FileUpload:Bytes,Replaced.FileUpload:Replaced," \
                 "Time.FileUpload:Time,Result.FileUpload:Result", NodeClass.find_by!(name: "UploadList").children
  end

  test "a download task's page opens the download tool with the project's transcription tasks" do
    task = file_task("download")
    tu = join(task, @bob)
    @alpha.update!(download_task: task)
    Kit.create!(task: tasks(:alpha_task_one), kit_type: kit_types(:basic), state: "done", uid: "done-#{SecureRandom.hex(3)}")
    sign_in_as @bob

    data = work(tu)
    assert_equal "download", data["tool"]
    assert data["may_download"]
    assert_equal({ "last_iid" => 0, "records" => [] }, data["file_log"])
    names = data["tasks"].map { |t| t["name"] }
    assert_includes names, "alpha_task_one"
    assert_not_includes names, task.name, "the download task's own logs aren't transcripts"
    assert_equal 1, data["tasks"].find { |t| t["name"] == "alpha_task_one" }["done_kits"]
    assert_equal "has_kit", tu.reload.state
  end

  test "a kit made before the task became a download task still opens the download page" do
    task = Task.create!(name: "late-#{SecureRandom.hex(3)}", project: @alpha, workflow: @workflow,
                        kit_type: kit_types(:basic), status: "active")
    tu = join(task, @bob)
    @alpha.update!(download_task: task)
    kit = Kit.create!(task: task, kit_type: kit_types(:basic), state: "assigned", user_id: @bob.id,
                      uid: "early-#{SecureRandom.hex(3)}")
    tu.update!(state: "has_kit", kit_oid: kit.uid)
    task.update!(kit_type: KitType.find_by!(name: "File Download"))
    sign_in_as @bob

    data = work(tu)
    assert_equal "download", data["tool"]
    assert_equal kit.uid, data["initt"]["_id"], "the same kit, not a new one"
  end

  test "Make Download Task and Make Upload Task give a fresh task its page" do
    sign_in_as @alice # owner
    downloads = Task.create!(name: "dl-#{SecureRandom.hex(3)}", project: @alpha, workflow: workflows(:orderly),
                             kit_type: kit_types(:basic), status: "active")
    patch "/projects/#{@alpha.id}", params: { download_task_id: downloads.id }, as: :json
    assert_equal({ "download" => "set" }, response.parsed_body["file_tool"])
    downloads.reload
    assert_equal [ "File Download", "OnTheFly" ], [ downloads.kit_type.name, downloads.workflow.name ]

    uploads = Task.create!(name: "ul-#{SecureRandom.hex(3)}", project: @alpha, workflow: @workflow,
                           kit_type: kit_types(:basic), status: "active")
    patch "/projects/#{@alpha.id}", params: { s3_upload_task_id: uploads.id }, as: :json
    assert_equal({ "upload" => "set" }, response.parsed_body["file_tool"])
    assert_equal "File Upload", uploads.reload.kit_type.name

    # Again: nothing to do.
    patch "/projects/#{@alpha.id}", params: { download_task_id: nil }, as: :json
    patch "/projects/#{@alpha.id}", params: { download_task_id: downloads.id }, as: :json
    assert_equal({ "download" => "already" }, response.parsed_body["file_tool"])
  end

  test "a task that holds transcription work keeps its kit type, and still becomes the download task" do
    task = tasks(:alpha_task_one)
    Annotation.create!(task_id: task.id, kit_id: 0, tree_id: 0, user_id: @alice.id, message: "add",
                       value: "5:SegmentListItem,6:Arc,7:Text,8:Speaker", last_iid: 8)
    sign_in_as @alice
    patch "/projects/#{@alpha.id}", params: { download_task_id: task.id }, as: :json
    assert_equal({ "download" => "kept" }, response.parsed_body["file_tool"])
    assert_equal task.id, @alpha.reload.download_task_id
    assert_equal kit_types(:basic), task.reload.kit_type
  end

  test "someone outside the download task is told so, and gets no task list" do
    task = file_task("download")
    tu = join(task, @bob)
    sign_in_as @bob # the project has no download task

    data = work(tu)
    assert_equal false, data["may_download"]
    assert_not data.key?("tasks")
  end

  test "a download task member may read the project's transcripts from /kits/all, and nobody else's" do
    task = file_task("download")
    join(task, @bob)
    sign_in_as @bob

    get "/kits/all", params: { task_id: tasks(:alpha_task_one).id }, as: :json
    assert_response :forbidden

    @alpha.update!(download_task: task)
    get "/kits/all", params: { task_id: tasks(:alpha_task_one).id }, as: :json
    assert_response :success
    get "/kits/all", params: { task_id: tasks(:beta_task_one).id }, as: :json
    assert_response :forbidden
  end

  test "an event is recorded in the kit and comes back with the page" do
    task = file_task("download")
    tu = join(task, @bob)
    @alpha.update!(download_task: task)
    sign_in_as @bob
    work(tu)

    group = "1:DownloadListItem,2:Task,3:Kits,4:Options,5:File,6:Time,7:Result"
    reply = record(tu, [
      { node: "0", message: "add", value: { value: group } },
      { node: 2, message: "change", value: { value: "12 alpha_task_one" } },
      { node: 3, message: "change", value: { value: "4" } },
      { node: 7, message: "change", value: { value: "downloaded" } }
    ])
    assert_equal [ "add", "change", "change", "change" ], reply.map { |r| r["message"] }
    assert reply.none? { |r| r["error"] || r["redirect"] }

    data = work(tu)
    assert_equal 7, data["file_log"]["last_iid"]
    assert_equal [ { "iid" => 1, "name" => "DownloadListItem",
                     "values" => { "Task" => "12 alpha_task_one", "Kits" => "4", "Options" => nil,
                                   "File" => nil, "Time" => nil, "Result" => "downloaded" } } ],
                 data["file_log"]["records"]

    kit = Kit.find_by!(uid: tu.reload.kit_oid)
    assert_equal [], kit.snapshot.then { Segment.where(tree_id: kit.tree_id).to_a }, "no transcript comes of it"

    # A task admin reads it from the Kits tab, read-only, through the same page.
    sign_in_as @alice
    get "/workflows/#{@workflow.id}/read_only/#{kit.uid}"
    assert_response :success
    data = JSON.parse(response.body[/window\.ldc_work_work = (\{.*?\});$/, 1])
    assert_equal "download", data["tool"]
    assert data["initt"]["read_only"]
    assert_equal "downloaded", data["file_log"]["records"].sole["values"]["Result"]
  end

  test "an upload task's page says whether the user may upload" do
    task = file_task("upload")
    tu = join(task, @bob)
    sign_in_as @bob

    with_s3_sessions do
      data = work(tu)
      assert_equal "upload", data["tool"]
      assert_equal false, data["upload_task_set"]
      assert_equal false, data["may_upload"]
      assert_equal({ "bucket" => S3SessionToggleHelpers::S3_TEST_BUCKET, "project_id" => @alpha.id }, data["s3_project"])

      @alpha.update!(s3_upload_task: task)
      data = work(tu)
      assert data["upload_task_set"]
      assert data["may_upload"]
    end
  end

  test "a transcription kit's page is unchanged" do
    kit = Kit.create!(task: tasks(:alpha_task_one), kit_type: kit_types(:basic), state: "assigned",
                      user_id: @bob.id, uid: "plain-#{SecureRandom.hex(3)}")
    sign_in_as @bob
    get "/workflows/#{workflows(:orderly).id}/read_only/#{kit.uid}"
    assert_response :success
    json = response.body[/window\.ldc_work_work = (\{.*?\});$/, 1]
    assert json
    data = JSON.parse(json)
    assert_not data.key?("tool")
    assert_not data.key?("file_log")
  end
end
