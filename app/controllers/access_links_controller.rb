# Invitations: the only way an account is created (there is no public signup).
#
# An administrator or portal manager creates the account by name + email and
# gets back a one-time URL, valid 7 days. They pass it on themselves — copied
# into an email of their own, by default, since this app sends none — or, on an
# instance with MAIL_ENABLED, ask for it to be emailed from here as well
# (send_email). Whoever claims it is activated, signed in, and asked to choose a
# password (and to set up two-step sign-in, where that's on). The same link,
# minted again for an existing address, is how someone who is locked out or has
# forgotten their password gets back in.
#
# The link is /access/:id#<token> and claiming it takes two steps, which is not
# decoration: a link that is spent by a GET is spent by anything that fetches
# it, and a URL sitting in an email or a chat message is fetched by preview
# bots, URL-defence proxies and mail scanners before its recipient ever clicks.
# Each of those used to activate the account, spend the single-use link and be
# handed the session, leaving the real recipient told the link was no longer
# valid. So #show has no side effect at all, the token travels in the fragment
# where the browser never sends it, and #claim — a POST from the page's own
# script — is the only thing that spends anything.
class AccessLinksController < ApplicationController
  allow_unauthenticated_access only: %i[ show claim ]
  skip_before_action :require_unexpired_password, only: %i[ show claim ]
  skip_before_action :require_mfa_enrollment, only: %i[ show claim ]

  # Every account a link was ever made for, with what became of its latest one.
  #
  # This lists by access_created_at, not by access_digest. Listing by the digest
  # made the page a list of outstanding links only, so a row vanished at the
  # moment its link was claimed — indistinguishable, to the administrator who
  # had just sent it, from the invitation never having been recorded.
  def index
    respondj do
      allow(:portal_manager) do
        creators = User.where(id: User.access_linked.select(:access_created_by)).pluck(:id, :name).to_h
        {
          # Whether the form can offer to email the link (MAIL_ENABLED).
          mail_enabled: Rails.application.config.x.mail_enabled,
          users: User.access_linked.sorted.map do |user|
            {
              id: user.id,
              name: user.name,
              email: user.email_address,
              created_at: user.access_created_at,
              created_by: creators[user.access_created_by],
              activated: user.activated,
              state: user.access_link_state
            }
          end
        }
      end
    end
  end

  # Mint a link. Creates the account when the address is new; for an address
  # that already exists this just issues a fresh link, which is the recovery
  # path for someone who signed out.
  def create
    respondj do
      allow(:portal_manager) do
        email = params[:email_address].to_s.strip
        name = params[:name].to_s.strip
        user = User.find_by(email_address: email.downcase)
        if user && outranks_caller?(user)
          { error: refused("Only an administrator can create a link for #{user.name}."), status: 403 }
        elsif user
          mint user
        else
          create_and_mint name, email
        end
      end
    end
  end

  # Cut an outstanding link off. The same rank rule as minting one: a portal
  # manager may not do this to a peer or an admin. Minting is barred there
  # because it means acting as them; revoking is barred because it is the other
  # half of the same power — being able to cut an administrator off is not
  # something the role should carry.
  def destroy
    respondj do
      allow(:portal_manager) do
        user = User.find_by(id: params[:id])
        if user.nil?
          { error: "No such account.", status: 404 }
        elsif outranks_caller?(user)
          { error: refused("Only an administrator can revoke #{user.name}'s link."), status: 403 }
        elsif !user.access_link_pending?
          # Nothing to cut off, and saying so beats recording a revocation of
          # a link that was already claimed or already gone.
          { error: "#{user.name} has no link outstanding.", status: 422 }
        else
          user.revoke_access_link!
          audit("access_link.revoked", user: user, actor: current_user)
          { ok: "invitation link for #{user.name} revoked" }
        end
      end
    end
  end

  # The claim page. Deliberately does nothing: it does not look the user up,
  # does not touch the digest, and in the usual case never sees the token,
  # which is in the fragment. Safe for anything at all to fetch.
  def show
    @user_id = params[:id]
    # Only set by the legacy /access/:id/:token form, for links already sent.
    @token = params[:token].to_s
    render :claim
  end

  # Spending the link. Everything that used to happen on GET happens here.
  def claim
    user = User.find_by(id: params[:id])
    if user.nil? || !user.authenticated?(:access, params[:token].to_s)
      redirect_to new_session_path,
        alert: "That access link is no longer valid. Please ask an administrator for a new one."
      return
    end

    unless user.activated?
      user.activate
      audit("account.activated", user: user, via: "access_link")
    end
    user.clear_access_digest # single use
    audit("access_link.used", user: user)
    user.clear_sign_in_failures # an administrator's link is a way past a lock, too
    # A link stands in for the password, not for the authenticator: with MFA
    # set up, the code is still asked for, and the password page follows.
    if user.mfa_challenge?
      begin_mfa_challenge(user, password_set_without_current: true)
      return redirect_to new_session_mfa_path
    end
    start_new_session_for user
    # The link is how someone gets in without knowing the password, a new
    # account's or a forgotten one, so they choose one now, without being asked
    # for the old one. The flag lives in this session only.
    session[:password_set_without_current] = true
    redirect_to edit_account_password_path, notice: "Welcome, #{user.name}. Choose a password to finish signing in."
  end

  private

  # A link signs its holder in as that user, so minting one is acting as them.
  # A portal manager may do that for anyone below them, not for a peer or an
  # admin: that would turn the portal manager role into admin.
  def outranks_caller?(user)
    return false if admin?
    user.admin? || user.portal_manager?
  end

  def create_and_mint(name, email)
    user = User.new(name: name, email_address: email)
    user.assign_generated_password
    if user.save
      audit("account.created", user: user, actor: current_user, via: "invitation")
      mint user
    else
      { errors: user.errors.full_messages }
    end
  end

  def mint(user)
    token = user.create_access_digest(current_user.id)
    # The token goes in the fragment, not the path: a fragment is never sent to
    # the server, so it cannot reach an access log here or in anything in
    # front of this app. (filter_secret_paths.rb masks the legacy path form in
    # Rails' own log, which is all it can reach.)
    url = access_link_url(user.id, anchor: token)
    # Emailed as well, when asked and there's mail to send it with. The URL is
    # always returned too: it's shown once, and copying it stays possible.
    asked = ActiveModel::Type::Boolean.new.cast(params[:send_email]) && Rails.application.config.x.mail_enabled
    emailed = asked && email_invitation(user, url)
    audit("access_link.created", user: user, actor: current_user, emailed: (emailed if asked))
    {
      ok: emailed ? "invitation emailed to #{user.email_address}" : "invitation link created for #{user.name}",
      name: user.name,
      email: user.email_address,
      activated: user.activated,
      emailed: !!emailed,
      email_failed: !!asked && !emailed,
      url: url
    }
  end

  # Whether it was sent. Sent here rather than by a background job: a job's
  # arguments are kept in the queue's database for a day or so after it runs, and
  # one of these is the link itself, which we otherwise only hold a digest of.
  # It also means whoever is inviting hears about it when it can't be sent.
  #
  # Whatever goes wrong, the caller still has to show the link. It has been made,
  # it has replaced any earlier one, and this is the only time it can be shown.
  def email_invitation(user, url)
    UserMailer.invitation(user, url, current_user).deliver_now
    true
  rescue StandardError => e
    Rails.logger.error("could not email an invitation to user #{user.id}: #{e.class}: #{e.message}")
    false
  end
end
