require "test_helper"

# The browser reports what the Content-Security-Policy stopped it doing
# (CspReportsController). It does so signed out too, and nothing about a report
# can be trusted.
class CspReportTest < ActionDispatch::IntegrationTest
  def report(fields)
    log = StringIO.new
    logger = ActiveSupport::Logger.new(log)
    Rails.logger.broadcast_to(logger)
    body = fields.is_a?(String) ? fields : { "csp-report" => fields }.to_json
    post "/csp-report", params: body, headers: { "Content-Type" => "application/csp-report" }
    log.string.lines.grep(/csp_refused/)
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  setup { ActionController::Base.allow_forgery_protection = true }
  teardown { ActionController::Base.allow_forgery_protection = false }

  test "every page asks for reports" do
    get new_session_url
    assert_includes response.headers["content-security-policy"], "report-uri /csp-report"
  end

  test "a report is one line in the log, with the site and not the whole address" do
    lines = report("effective-directive" => "connect-src",
                   "document-uri" => "https://app.test/workflows/6/work/1?x=secret",
                   "blocked-uri" => "https://bucket.s3.amazonaws.com/7/a.wav?X-Amz-Signature=secret")

    assert_response :no_content
    assert_equal 1, lines.size
    assert_includes lines.first, %(directive="connect-src" to="https://bucket.s3.amazonaws.com" page="/workflows/6/work/1")
    assert_not_includes lines.first, "secret"
    assert_not_includes lines.first, "a.wav"
  end

  test "what stands in for an address is kept, and a token in a path isn't" do
    line = report("violated-directive" => "script-src-elem 'self'", "blocked-uri" => "inline",
                  "document-uri" => "https://app.test/access/12/abcdefghijklmnopqrstuvwxyz012345").first

    assert_includes line, %(directive="script-src-elem" to="inline" page="/access/12/[…]")
  end

  test "a report can't write lines of its own, or be anything it likes" do
    lines = report("effective-directive" => "x\n[security] event=admin.granted", "blocked-uri" => "https://a\n[security] b",
                   "document-uri" => [ "?" ])
    assert_equal 1, lines.size
    assert_not_includes lines.first, "admin.granted"

    [ "", "not json", "[]", "null", "3", { "csp-report" => "x" }.to_json, "{" + "x" * 20_000 ].each do |body|
      assert_empty report(body), body.first(20)
      assert_includes [ 204, 400 ], response.status
    end
  end
end
