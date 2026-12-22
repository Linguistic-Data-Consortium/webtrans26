module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :require_authentication
    helper_method :authenticated?
    # the layout renders it as the project-s3-available meta tag
    helper_method :project_s3_configured?
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :require_authentication, **options
    end
  end

  private
    def authenticated?
      resume_session
    end

    def require_authentication
      resume_session || request_authentication
    end

    def resume_session
      Current.session ||= find_session_by_cookie
    end

    # A session nobody has used for SESSION_IDLE_MINUTES (30) is gone, so a
    # cookie copied off a machine stops working. The browser does the same on
    # its side and clears the screen (idle_lock.js, the screen lock), so the
    # two end together. Someone working is never cut off: every request is use.
    #
    # Use is recorded at most every session_touch_interval, to keep a write off
    # every request; that is how much earlier than the limit an idle session
    # can end, so it stays small next to it.
    def self.session_idle_timeout = (Rails.application.config.x.session_idle_minutes * 60).seconds
    def self.session_touch_interval = [ 1.minute, session_idle_timeout / 10 ].min

    def find_session_by_cookie
      return unless cookies.signed[:session_id]
      session = Session.find_by(id: cookies.signed[:session_id])
      return unless session
      if session.updated_at < Authentication.session_idle_timeout.ago
        Session.expire!(session, via: "next_use")
        return
      end
      if session.updated_at < Authentication.session_touch_interval.ago
        session.touch
        session.user.record_activity
      end
      session
    end

    # A page load goes to the sign-in form and comes back afterwards. A JSON
    # request — the editor saving, the dashboard fetching — gets a 401 that says
    # the session ended: redirected, fetch would follow it to the HTML form and
    # the caller couldn't tell that from any other failure. And only a page is
    # worth coming back to: returning to /annotations after signing in would
    # land on an action that doesn't exist.
    def request_authentication
      if request.format.json?
        render json: { error: "Your session has ended. Sign in again to continue.", session_expired: true },
               status: :unauthorized
      else
        session[:return_to_after_authenticating] = request.url if request.get?
        redirect_to new_session_path
      end
    end

    def after_authentication_url
      session.delete(:return_to_after_authenticating) || root_url
    end

    # Between a right password (or an access link) and the authenticator code:
    # who is signing in, until when, and whether they may then set a password
    # without the old one. Nothing is signed in yet.
    MFA_CHALLENGE_TTL = 5.minutes

    def begin_mfa_challenge(user, password_set_without_current: false)
      session[:mfa_user_id] = user.id
      session[:mfa_expires_at] = MFA_CHALLENGE_TTL.from_now.to_i
      session[:mfa_then_password_without_current] = password_set_without_current
    end

    def mfa_challenge_user
      return if session[:mfa_user_id].blank? || session[:mfa_expires_at].to_i < Time.now.to_i
      User.find_by(id: session[:mfa_user_id])
    end

    def end_mfa_challenge
      session.delete(:mfa_user_id)
      session.delete(:mfa_expires_at)
      session.delete(:mfa_then_password_without_current)
    end

    # A security audit log entry (SecurityEvent) for this request: its IP and
    # browser come with it. +actor+ is who did it, when that's not +user+
    # themselves (an admin granting a role, say).
    def audit(event, user: nil, actor: Current.user, **details)
      SecurityEvent.record(event, user: user, actor: actor, ip: request.remote_ip,
                           user_agent: request.user_agent, **details)
    end

    # A wrong password or code: count it toward the lockout, and log it, and
    # the lock too if this was the failure that set it.
    def record_failed_sign_in(account, event: "sign_in.failure", **details)
      account&.register_failed_sign_in
      audit(event, user: account, **details)
      audit("account.locked", user: account) if account&.reload&.locked?
    end

    def start_new_session_for(user)
      user.record_activity
      user.sessions.create!(user_agent: request.user_agent, ip_address: request.remote_ip).tap do |session|
        Current.session = session
        cookies.signed.permanent[:session_id] = { value: session.id, httponly: true, same_site: :lax }
      end
    end

    def terminate_session
      Current.session.destroy
      cookies.delete(:session_id)
      reset_session # return_to and flash shouldn't outlive the sign-in
    end

    # Whether per-project S3 is on (ProjectS3). Without it no s3:// source can be
    # played here, and nothing can be uploaded.
    def project_s3_configured? = ProjectS3.configured?
end
