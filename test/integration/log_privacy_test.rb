require "test_helper"

# What the production log must never hold: the text of a transcript, what people
# write about one, and anything that would let its reader sign in as someone.
# Logs are kept, copied and shipped to places with other readers than the app
# has. Checked by doing the things, at production's log level, and searching all
# that was written, because each leak so far came from somewhere different: a
# stray `puts`, the request's parameters, a background job's arguments.
class LogPrivacyTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  # Everything written to the log and to standard output, which in production is
  # the same place.
  def logged(&)
    log = StringIO.new
    logger = ActiveSupport::Logger.new(log, level: :info)
    Rails.logger.broadcast_to(logger)
    out, err = capture_io(&)
    log.string + out + err
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  test "the text of a transcript, and comments on it" do
    root = NodeClass.where(name: "ArcTranscription:Root").first_or_create!
    root.update!(class_def: ClassDef.where(name: "ArcTranscription").first_or_create!)
    task = Task.create!(name: "log-privacy", project: projects(:alpha), workflow: workflows(:on_the_fly), status: "active",
                        kit_type: KitType.create!(name: "log-privacy", node_class: root))
    tu = TaskUser.create!(task: task, user: users(:bob), state: "needs_kit")

    log = logged do
      sign_in_as users(:bob)
      get "/workflows/#{tu.id}/work/#{workflows(:on_the_fly).id}"
      kit = Kit.find_by!(uid: tu.reload.kit_oid)
      annotate = ->(*messages) do
        post "/annotations", as: :json, params: { task_user_id: tu.id,
          json: { kit_uid: kit.uid, client_time: 1, messages: messages }.to_json }
        assert response.parsed_body.none? { |r| r["error"] }, response.body
      end
      annotate.({ node: "0", message: "add", value: { value: "1:SegmentListItem,2:Arc,3:Text,4:Speaker" } },
                { node: 3, message: "change", value: { value: "spoken-words" } })
      get "/kits/get", params: { uid: kit.uid, task_user_id: tu.id, mode: "two" }, as: :json
      assert_includes response.body, "spoken-words", "the text was saved, so it could have been logged"

      sign_in_as users(:admin)
      patch change_kit_state_kits_path, params: { kit: { uid: kit.uid, state: "broken", broken_comment: "typed-comment" } }
    end

    assert_includes log, "Started POST \"/annotations\"", "nothing was captured"
    assert_not_includes log, "spoken-words"
    assert_not_includes log, "typed-comment"
  end

  test "passwords, and the links that stand in for them" do
    invited = nil
    log = logged do
      post session_url, params: { email_address: users(:bob).email_address, password: "mistyped-password" }
      post session_url, params: { email_address: "password-in-the-wrong-box", password: "x" }

      with_mail_enabled do
        sign_in_as users(:admin)
        post "/access_links", params: { name: "newperson", email_address: "new@example.org", send_email: true }, as: :json
        invited = response.parsed_body["url"].split("#").last
        post "/passwords", params: { email_address: users(:alice).email_address }
        perform_enqueued_jobs
      end
    end

    assert_equal 2, ActionMailer::Base.deliveries.size, "both emails went, so both could have been logged"
    reset = ActionMailer::Base.deliveries.last.body.encoded[%r{passwords/\S*?([\w=-]{40,})}, 1]
    assert_includes log, "MailDeliveryJob", "nothing was captured"
    { "a mistyped password" => "mistyped-password", "a password typed as an address" => "password-in-the-wrong-box",
      "an invitation's token" => invited, "a reset link's token" => reset }.each do |what, secret|
      assert secret.present?, "the test has no #{what} to look for"
      assert_not_includes log, secret, "the log holds #{what}"
    end
  end

  # Standard output is the log in production, with none of its filtering.
  test "no controller prints" do
    printing = Dir[Rails.root.join("app/controllers/**/*.rb")].select do |file|
      File.readlines(file).any? { |line| line.match?(/^\s*(puts|print|pp|p)[ (](?!=)/) }
    end
    assert_empty printing
  end
end
