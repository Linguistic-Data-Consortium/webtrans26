require "test_helper"

class AccessLinksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin)      # system admin
    @pat = users(:pat)          # portal manager (via the portal_managers group fixture)
    @alice = users(:alice)      # ordinary user
  end

  def mint_for(email, name)
    post access_links_url, params: { email_address: email, name: name }, as: :json
    JSON.parse(@response.body)
  end

  # The token is in the fragment, so a test has to split it out the way the
  # page's script does: the browser sends the path, the script posts the token.
  def split(url)
    path, token = URI.parse(url).then { |u| [ u.path, u.fragment ] }
    [ path, token, path[%r{/access/(\d+)}, 1] ]
  end

  # What opening the link does in a browser: fetch the page, then post what the
  # page's own form carries. Taking the id from the rendered form rather than
  # from the path is the point -- the form is the only thing that tells #claim
  # which account this is, and a harness that supplies it from elsewhere would
  # pass with the field missing.
  def claim(url)
    path, token, = split(url)
    get path
    id = css_select("#fragment-claim-id").first&.[]("value")
    post claim_access_link_url, params: { id: id, token: token }
  end

  # ── create ───────────────────────────────────────────────────────────────

  test "an admin can create an account and get a one-time link back" do
    sign_in_as @admin
    assert_difference -> { User.count }, 1 do
      @body = mint_for("newbie@example.com", "newbie")
    end
    user = User.find_by(email_address: "newbie@example.com")
    assert_equal "newbie", user.name
    assert_not user.activated, "a new account starts inactive"
    assert user.access_digest.present?, "the link's digest is stored"
    assert_equal @admin.id, user.access_created_by
    assert_match %r{/access/#{user.id}#}, @body["url"]
  end

  test "a portal manager can create a link too" do
    sign_in_as @pat
    assert_difference -> { User.count }, 1 do
      mint_for("pm-invited@example.com", "pminvited")
    end
  end

  test "a portal manager cannot create a link for an admin" do
    sign_in_as @pat
    body = mint_for(@admin.email_address, @admin.name)
    assert_response :forbidden
    assert_nil body["url"]
    assert_nil @admin.reload.access_digest
  end

  test "a portal manager cannot create a link for another portal manager" do
    other = users(:charlie)
    GroupUser.create!(group: groups(:portal_managers), user: other)
    sign_in_as @pat
    mint_for(other.email_address, other.name)
    assert_response :forbidden
    assert_nil other.reload.access_digest
  end

  test "a portal manager can still create a link for an ordinary user" do
    sign_in_as @pat
    body = mint_for(@alice.email_address, @alice.name)
    assert_response :success
    assert body["url"].present?
  end

  test "an admin can create a link for a portal manager" do
    sign_in_as @admin
    body = mint_for(@pat.email_address, @pat.name)
    assert body["url"].present?
  end

  test "an ordinary user cannot create a link" do
    sign_in_as @alice
    assert_no_difference -> { User.count } do
      body = mint_for("nope@example.com", "nope")
      assert_equal "Permission denied.", body["error"]
    end
    assert_response :forbidden
  end

  # Recovery path: someone who signed out gets a fresh link on the same
  # address, without a second account being created.
  test "minting for an existing address re-issues a link instead of creating a user" do
    sign_in_as @admin
    mint_for("again@example.com", "again")
    user = User.find_by(email_address: "again@example.com")
    first_digest = user.access_digest

    assert_no_difference -> { User.count } do
      body = mint_for("again@example.com", "ignored-name")
      assert_match %r{/access/#{user.id}#}, body["url"]
    end
    assert_not_equal first_digest, user.reload.access_digest, "a new token replaces the old one"
    assert_equal "again", user.name, "the existing name is kept"
  end

  test "an invalid name comes back as errors, with no account created" do
    sign_in_as @admin
    assert_no_difference -> { User.count } do
      body = mint_for("bad@example.com", "not a valid name")
      assert body["errors"].any? { |e| e.match?(/Name/i) }
    end
  end

  test "a duplicate name comes back as errors" do
    sign_in_as @admin
    assert_no_difference -> { User.count } do
      body = mint_for("other@example.com", @alice.name)
      assert body["errors"].any? { |e| e.match?(/Name/i) }
    end
  end

  # ── show (the link itself) ───────────────────────────────────────────────

  test "opening the link activates the account and signs the user in" do
    sign_in_as @admin
    url = mint_for("clicker@example.com", "clicker")["url"]
    delete session_url # the administrator's own session goes away

    user = User.find_by(email_address: "clicker@example.com")
    assert_difference -> { user.sessions.count }, 1 do
      claim url
    end
    assert_redirected_to edit_account_password_path # to choose a password
    assert user.reload.activated, "the account is activated by the click"
    assert_nil user.access_digest, "the link is spent"
  end

  test "a link more than a week old doesn't sign anyone in" do
    sign_in_as @admin
    url = mint_for("late@example.com", "late")["url"]
    delete session_url

    user = User.find_by(email_address: "late@example.com")
    user.update_columns(access_created_at: 8.days.ago)
    assert_no_difference -> { user.sessions.count } do
      claim url
    end
    assert_redirected_to new_session_path
    assert_not user.reload.activated
  end

  test "the link works only once" do
    sign_in_as @admin
    url = mint_for("oneshot@example.com", "oneshot")["url"]
    delete session_url

    user = User.find_by(email_address: "oneshot@example.com")
    claim url
    assert_redirected_to edit_account_password_path

    assert_no_difference -> { user.sessions.count } do
      claim url
    end
    assert_redirected_to new_session_path
    assert_match(/no longer valid/, flash[:alert])
  end

  test "a wrong token does not sign anyone in" do
    sign_in_as @admin
    mint_for("wrongtoken@example.com", "wrongtoken")
    delete session_url

    user = User.find_by(email_address: "wrongtoken@example.com")
    assert_no_difference -> { user.sessions.count } do
      post claim_access_link_url, params: { id: user.id, token: "not-the-real-token" }
    end
    assert_redirected_to new_session_path
    assert_not user.reload.activated
  end

  test "an unknown user id does not sign anyone in" do
    post claim_access_link_url, params: { id: 0, token: "whatever" }
    assert_redirected_to new_session_path
  end

  # A user with no outstanding link (digest cleared) can't be signed in by
  # guessing — authenticated? returns false on a nil digest.
  test "a user with no outstanding link cannot be signed in" do
    assert_nil @alice.access_digest
    assert_no_difference -> { @alice.sessions.count } do
      post claim_access_link_url, params: { id: @alice.id, token: "anything" }
    end
    assert_redirected_to new_session_path
  end

  # ── the page spends nothing: the whole reason for the two steps ──────────

  # A link in an email or a message is fetched by things that are not its
  # recipient — preview bots, URL-defence proxies, mail scanners. Before the
  # claim step existed, each of those activated the account, spent the
  # single-use link and was handed the session, and the recipient was told the
  # link was no longer valid.
  test "fetching the page does not spend the link, activate anyone, or sign anyone in" do
    sign_in_as @admin
    url = mint_for("previewed@example.com", "previewed")["url"]
    delete session_url

    user = User.find_by(email_address: "previewed@example.com")
    path, = split(url)

    assert_no_difference -> { user.sessions.count } do
      3.times { get path }   # as many previewers as you like
    end
    assert_response :success
    assert user.reload.access_digest.present?, "the link is still unspent"
    assert_not user.activated, "the account is still inactive"

    # And the recipient's own claim still works afterwards.
    assert_difference -> { user.sessions.count }, 1 do
      claim url
    end
    assert_redirected_to edit_account_password_path
  end

  # The fragment is what keeps the token off the wire. If the page ever starts
  # needing it in the path, that protection is gone.
  test "the page needs no token: the token is in the fragment, which is never sent" do
    sign_in_as @admin
    url = mint_for("fragment@example.com", "fragment")["url"]
    delete session_url

    path, token = split(url)
    assert token.present?, "the token is in the fragment"
    assert_not_includes path, token, "and not in the path the browser sends"

    get path
    assert_response :success
    assert_no_match token, @response.body, "the page cannot echo a token it never received"
  end

  # The whole flow rests on one inline script, and the policy admits no inline
  # script without the request's nonce. A page that renders and a page whose
  # script runs are different things.
  test "the page's script carries a nonce the policy admits" do
    sign_in_as @admin
    url = mint_for("nonce@example.com", "nonce")["url"]
    delete session_url

    path, = split(url)
    get path
    nonce = @response.body[/<script[^>]*\bnonce="([^"]+)"/, 1]
    assert nonce.present?, "the claim script must be nonced or it will not run"
    assert_includes @response.headers["Content-Security-Policy"].to_s, "'nonce-#{nonce}'"
  end

  # Links handed out before the claim step existed carry the token in the path.
  # They must still work, and must still not be spent by a fetch.
  test "a legacy path link is honoured, and fetching it still spends nothing" do
    sign_in_as @admin
    url = mint_for("legacy@example.com", "legacy")["url"]
    delete session_url

    user = User.find_by(email_address: "legacy@example.com")
    _, token = split(url)
    legacy = legacy_access_link_path(user.id, token)

    assert_no_difference -> { user.sessions.count } do
      get legacy
    end
    assert_response :success
    assert user.reload.access_digest.present?, "a fetch of the legacy URL spends nothing"
    # The page carries the token forward so the script can post it.
    assert_match token, @response.body

    assert_difference -> { user.sessions.count }, 1 do
      post claim_access_link_url, params: { id: user.id, token: token }
    end
  end

  # ── index ────────────────────────────────────────────────────────────────

  test "index lists accounts a link was made for" do
    sign_in_as @admin
    mint_for("pending@example.com", "pending")
    get access_links_url, as: :json
    rows = JSON.parse(@response.body)["users"]
    row = rows.find { |r| r["email"] == "pending@example.com" }
    assert row, "the pending link is listed"
    assert_equal @admin.name, row["created_by"]
    assert_equal false, row["activated"]
  end

  # The reported complaint: an invitation made and then used left no trace, so
  # the administrator could not tell it from one that was never recorded.
  test "a used link stays on the index, marked used" do
    sign_in_as @admin
    url = mint_for("spent@example.com", "spent")["url"]
    claim url # spends it, and switches the session to the new user
    delete session_url

    sign_in_as @admin
    get access_links_url, as: :json
    row = JSON.parse(@response.body)["users"].find { |r| r["email"] == "spent@example.com" }
    assert row, "a used invitation is still a record of an invitation"
    assert_equal "used", row["state"]
    assert_equal true, row["activated"]
    assert_equal @admin.name, row["created_by"]
  end

  test "an outstanding link is told apart from one past its week" do
    sign_in_as @admin
    mint_for("fresh@example.com", "fresh")
    mint_for("stale@example.com", "stale")
    User.find_by(email_address: "stale@example.com").update_columns(access_created_at: 8.days.ago)

    get access_links_url, as: :json
    rows = JSON.parse(@response.body)["users"].index_by { |r| r["email"] }
    assert_equal "outstanding", rows["fresh@example.com"]["state"]
    # It used to be listed as "not used yet", which it is — and it no longer
    # works, which matters more.
    assert_equal "expired", rows["stale@example.com"]["state"]
  end

  # Minting again for the same address replaces the digest, so the row
  # describes the latest link and the earlier one is gone from the account.
  test "a fresh link for the same address puts the row back to outstanding" do
    sign_in_as @admin
    url = mint_for("again@example.com", "again")["url"]
    claim url
    delete session_url

    sign_in_as @admin
    mint_for("again@example.com", "again")
    get access_links_url, as: :json
    row = JSON.parse(@response.body)["users"].find { |r| r["email"] == "again@example.com" }
    assert_equal "outstanding", row["state"]
    assert_equal true, row["activated"], "the account stays activated; the link is what was reissued"
  end

  # ── revoke ───────────────────────────────────────────────────────────────

  test "revoking stops the link working and says so, without touching the account" do
    sign_in_as @admin
    url = mint_for("cutoff@example.com", "cutoff")["url"]
    user = User.find_by(email_address: "cutoff@example.com")

    delete revoke_access_link_url(user.id), as: :json
    assert_response :success
    assert_match(/revoked/, JSON.parse(@response.body)["ok"])
    assert_nil user.reload.access_digest
    assert user.access_revoked_at.present?
    assert User.exists?(user.id), "the account stays; only the link is cut off"

    delete session_url
    assert_no_difference -> { user.sessions.count } do
      claim url
    end
    assert_redirected_to new_session_path
  end

  # The whole reason for the column: both revoking and claiming empty the
  # digest, so without it the list has to call a revoked link "used".
  test "a revoked link reads as revoked, not as used" do
    sign_in_as @admin
    mint_for("revoked@example.com", "revoked")
    mint_for("claimed@example.com", "claimed")
    delete revoke_access_link_url(User.find_by(email_address: "revoked@example.com").id), as: :json

    get access_links_url, as: :json
    rows = JSON.parse(@response.body)["users"].index_by { |r| r["email"] }
    assert_equal "revoked", rows["revoked@example.com"]["state"]
    assert_equal "outstanding", rows["claimed@example.com"]["state"]
  end

  test "a new link after a revocation reads as outstanding, not still revoked" do
    sign_in_as @admin
    mint_for("second@example.com", "second")
    user = User.find_by(email_address: "second@example.com")
    delete revoke_access_link_url(user.id), as: :json
    mint_for("second@example.com", "second")

    assert_nil user.reload.access_revoked_at, "a new link is a new story"
    get access_links_url, as: :json
    row = JSON.parse(@response.body)["users"].find { |r| r["email"] == "second@example.com" }
    assert_equal "outstanding", row["state"]
  end

  test "revoking is recorded in the security log, with who did it" do
    sign_in_as @admin
    mint_for("logged@example.com", "logged")
    user = User.find_by(email_address: "logged@example.com")
    assert_difference -> { SecurityEvent.where(event: "access_link.revoked").count }, 1 do
      delete revoke_access_link_url(user.id), as: :json
    end
    event = SecurityEvent.where(event: "access_link.revoked").last
    assert_equal user.id, event.user_id
    assert_equal @admin.id, event.actor_id
  end

  test "there is nothing to revoke once a link has been used" do
    sign_in_as @admin
    url = mint_for("already@example.com", "already")["url"]
    claim url
    delete session_url

    sign_in_as @admin
    user = User.find_by(email_address: "already@example.com")
    delete revoke_access_link_url(user.id), as: :json
    assert_response :unprocessable_entity
    assert_match(/no link outstanding/, JSON.parse(@response.body)["error"])
    # And the row still says used, not revoked.
    assert_equal "used", user.reload.access_link_state
  end

  test "a portal manager cannot revoke an admin's link" do
    sign_in_as @admin
    mint_for(@admin.email_address, @admin.name)
    delete session_url

    sign_in_as @pat
    delete revoke_access_link_url(@admin.id), as: :json
    assert_response :forbidden
    assert @admin.reload.access_digest.present?, "the admin's link is untouched"
  end

  test "a portal manager can revoke an ordinary user's link" do
    sign_in_as @pat
    mint_for("ordinary@example.com", "ordinary")
    user = User.find_by(email_address: "ordinary@example.com")
    delete revoke_access_link_url(user.id), as: :json
    assert_response :success
    assert_nil user.reload.access_digest
  end

  test "an ordinary user cannot revoke a link" do
    sign_in_as @admin
    mint_for("safe@example.com", "safe")
    delete session_url

    sign_in_as @alice
    user = User.find_by(email_address: "safe@example.com")
    delete revoke_access_link_url(user.id), as: :json
    assert_response :forbidden
    assert user.reload.access_digest.present?
  end

  test "revoking an account that never had a link says so" do
    sign_in_as @admin
    delete revoke_access_link_url(@alice.id), as: :json
    assert_response :unprocessable_entity
  end

  test "an ordinary user cannot list outstanding links" do
    sign_in_as @alice
    get access_links_url, as: :json
    assert_response :forbidden
    assert_equal "Permission denied.", JSON.parse(@response.body)["error"]
  end

  # ── as the way accounts are made, with or without mail ──────────────────

  test "with mail off (the default), the link is only returned to copy, whatever is asked" do
    sign_in_as @pat
    assert_no_enqueued_emails do
      post access_links_url, params: { email_address: "invitee2@example.com", name: "invitee2", send_email: true }, as: :json
    end
    body = JSON.parse(@response.body)
    assert body["url"].present?
    assert_equal false, body["emailed"]
    get access_links_url, as: :json
    assert_equal false, JSON.parse(@response.body)["mail_enabled"]
  end

  test "with mail on, the link can be emailed from here as well as copied" do
    with_mail_enabled do
      sign_in_as @pat
      # Not through the job queue, which would keep the link in its database.
      assert_no_enqueued_jobs do
        assert_emails 1 do
          post access_links_url, params: { email_address: "invitee@example.com", name: "invitee", send_email: true }, as: :json
        end
      end
      body = JSON.parse(@response.body)
      assert body["emailed"]
      assert_not body["email_failed"]
      assert body["url"].present?, "still shown, in case the email doesn't arrive"
      assert_includes ActionMailer::Base.deliveries.last.body.encoded, body["url"]

      assert_no_emails do
        post access_links_url, params: { email_address: "other@example.com", name: "other", send_email: false }, as: :json
      end
      assert_not JSON.parse(@response.body)["email_failed"], "nothing was asked for, so nothing failed"
    end
  end

  test "when the email can't be sent, the inviter is told, and still gets the link" do
    failing_mail_server do
      sign_in_as @pat
      post access_links_url, params: { email_address: "invitee@example.com", name: "invitee", send_email: true }, as: :json

      assert_response :success
      body = JSON.parse(@response.body)
      assert_equal [ false, true ], body.values_at("emailed", "email_failed")
      assert_match(/link created/, body["ok"])
      invitee = User.find_by(email_address: "invitee@example.com")
      assert invitee.authenticated?(:access, body["url"].split("#").last), "the link shown is a working one"
      assert_equal false, SecurityEvent.where(event: "access_link.created").last.details["emailed"]
    end
  end

  test "an account made by invitation is in the security log, with who made it" do
    sign_in_as @pat
    mint_for("logged@example.com", "logged")
    e = SecurityEvent.where(event: "account.created").last
    assert_equal [ User.find_by(email_address: "logged@example.com").id, @pat.id, "invitation" ],
                 [ e.user_id, e.actor_id, e.details["via"] ]
  end
end

