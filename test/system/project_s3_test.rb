require "application_system_test_case"
require "fake_s3"

# Files going to and from a project's S3 area in a real browser. Everything else
# about this is tested with one side or the other stubbed, and the ways it has
# broken before were in between: what the browser could send as a body, and
# what it was allowed to send where.
class ProjectS3Test < ApplicationSystemTestCase
  include ProjectS3Helpers

  driven_by :headless_chrome_trusting_test_certificates

  setup do
    ViteStub.enabled = false
    @bob = users(:bob)
    @alpha = projects(:alpha)
    @workflow = workflows(:on_the_fly)
  end

  teardown { ViteStub.enabled = true }

  def with_fake_s3
    FakeS3.run do |s3|
      with_project_s3 do
        Aws.config[:s3] = s3.config
        yield s3
      end
    end
  end

  def sign_in
    visit new_session_path
    fill_in "email_address", with: @bob.email_address
    fill_in "password", with: "password123"
    click_on "Sign in"
    assert_no_current_path new_session_path
  end

  test "a file uploaded from the upload task arrives whole, and is recorded" do
    KitType.seed_file_tools!
    task = Task.create!(name: "uploads", project: @alpha, workflow: @workflow, status: "active",
                        kit_type: KitType.find_by!(name: "File Upload"))
    tu = TaskUser.create!(task: task, user: @bob, state: "needs_kit")
    @alpha.update!(s3_upload_task: task)
    # A name that has to be escaped in a URL, one way and no other.
    file = Rails.root.join("tmp", "take 1+2 #é 录音.wav")
    file.binwrite(Random.bytes(300_000))

    with_fake_s3 do |s3|
      sign_in
      visit "/workflows/#{tu.id}/work/#{@workflow.id}"
      fill_in "upload-folder", with: "interviews"
      attach_file "upload-files", file
      find("[data-testid=upload-start]").click

      within("[data-testid=file-activity-log]") { assert_text "uploaded" }
      key = "#{@alpha.id}/interviews/#{file.basename}"
      assert_equal [ key ], s3.files.keys
      assert_equal file.binread, s3.files[key]
      assert_text "no" # not a replacement

      # What the browser was given is the only thing it holds.
      assert_not_includes page.html, "the-secret-key"

      attach_file "upload-files", file
      find("[data-testid=upload-start]").click
      assert_text "uploaded (replaced)"

      program = Rails.root.join("tmp", "setup.exe")
      program.binwrite("MZ")
      asked = s3.requests.size
      attach_file "upload-files", program
      find("[data-testid=upload-start]").click
      assert_text "failed: Only audio, transcript and JSON files can be uploaded, not .exe."
      assert_equal asked, s3.requests.size, "it went to S3 anyway"
      program.delete
    end
  ensure
    file&.delete if file&.exist?
  end

  # A kit in a task of its own for bob, in the transcription tool.
  def open_kit_with(source)
    class_def = ClassDef.where(name: "ArcTranscription").first_or_create!
    root = NodeClass.where(name: "ArcTranscription:Root").first_or_create!
    root.update!(class_def: class_def)
    kit_type = KitType.create!(name: "s3-audio", node_class: root, constraints: { "web_audio" => "web_audio" })
    task = Task.create!(name: "s3-audio", project: @alpha, workflow: workflows(:orderly), kit_type: kit_type, status: "active")
    tu = TaskUser.create!(task: task, user: @bob, state: "needs_kit")
    Kit.create!(task: task, kit_type: kit_type, state: "unassigned", uid: "s3-audio-kit",
                source_uid: source, source: { uid: source })
    sign_in
    visit "/workflows/#{tu.id}/work/#{workflows(:orderly).id}"
  end

  def tone
    Rails.public_path.join("test_tone_10s.wav").binread
  end

  test "a kit's s3:// audio plays from a link to that file" do
    with_fake_s3 do |s3|
      s3.files["#{@alpha.id}/a b/tone+1.wav"] = tone
      s3.files["#{@alpha.id}/a b/other.wav"] = "not this kit's"
      open_kit_with "s3://a b/tone+1.wav"

      assert_selector "canvas.waveform-waveform.active", wait: 20
      reads = s3.requests.select { |r| r[:verb] == "GET" }
      assert reads.any? { |r| r[:headers]["range"] }, "the waveform reads the file in ranges"
      paths = reads.map { |r| r[:target].split("?").first }.uniq
      assert_equal [ "/#{ProjectS3Helpers::S3_TEST_BUCKET}/#{@alpha.id}/a%20b/tone%2B1.wav" ], paths
    end
  end

  # The same stand-in as some other site: the Content-Security-Policy lets the
  # page load audio only from places it names (AudioSources).
  test "audio on another site is refused, with the reason, until AUDIO_HOSTS names it" do
    hosts = Rails.application.config.x.audio_hosts
    FakeS3.run do |elsewhere|
      elsewhere.files["tone.wav"] = tone
      site = elsewhere.config[:endpoint]

      open_kit_with "#{site}/audio/tone.wav"
      assert_text "audio is at #{site}, which this server doesn't allow"
      assert_empty elsewhere.requests, "nothing was sent there"
      # Read here, so that the check after each test doesn't fail on it.
      refusals = page.driver.browser.logs.get(:browser).map(&:message).grep(/Content Security Policy/)
      assert_not_empty refusals

      Rails.application.config.x.audio_hosts = [ site ]
      visit current_path
      assert_selector "canvas.waveform-waveform.active", wait: 20
      assert_no_text "doesn't allow"
    end
  ensure
    Rails.application.config.x.audio_hosts = hosts
  end
end
