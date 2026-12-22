class ApplicationController < ActionController::Base
  include Authentication
  include SessionsHelper
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern
  prepend_before_action { Current.ip = request.remote_ip; Current.user_agent = request.user_agent }
  # A password past its age, or never chosen, has to be replaced before
  # anything else (AccountPasswordsController#edit).
  before_action :require_unexpired_password
  # With MFA_ENABLED, an authenticator has to be set up next (AccountMfasController).
  before_action :require_mfa_enrollment
  # A signed-in page isn't kept by the browser, so Back after the screen lock
  # (or a sign-out) can't bring its contents back. See idle_lock.js.
  after_action :forbid_caching_signed_in_pages

  # Handle Rack::Attack rate limiting
  rescue_from Rack::Attack::Throttle do |exception|
    respond_to do |format|
      format.html do
        flash[:error] = "Too many requests. Please try again in a few minutes."
        redirect_back fallback_location: root_path
      end
      format.json do
        render json: {
          error: 'Rate limit exceeded. Please try again later.'
        }, status: 429
      end
    end
  end

  def respondj
    respond_to do |format|
      format.json do
        o = yield
        if o.class == Hash and o[:status]
          render json: o, status: o[:status]
        else
          render json: o
        end
      end
    end
  end

  def allow(only)
    if only == :admin and admin?
      yield
    elsif only == :portal_manager and portal_manager? # portal_manager? already includes admins
      yield
    elsif only == :project_manager and project_manager?
      yield
    elsif only == :own and @instance.user_id == current_user.id
      yield
    elsif only == :any
      yield
    else
      { error: refused('Permission denied.'), status: 403 }
    end
  end
  
  def index_all(model:, only:)
    respondj do
      allow(only) do
        model.sorted.all.map(&:attributes)
      end
    end
  end

  def index_allm(only:)
    index_all model: @model, only: only
  end

  def index_own(model:)
    respondj do
      model.sorted.where(user_id: current_user.id).map(&:attributes)
    end
  end

  def index_ownm
    index_own model: @model
  end

  def custom_attributes(a)
  end

  def show_users(model:, params:, users:, only:)
    respondj do
      allow(only) do
        m = model.find(params[:id])
        a = m.attributes
        a[users[0]] = users[1].call(m) if users
        custom_attributes a
        a
      end
    end
  end

  def show_usersm(params:, users:, only:)
    show_users model: @model, params: params, users: users, only: only
  end

  def createj(model:, params:, only:, own: false)
    respondj do
      allow(only) do
        instance = model.new params
        instance.user_id = current_user.id if own
        if instance.save
          instance.attributes
        else
          { error: instance.errors.full_messages }
        end
      end
    end
  end

  def createjm(params:, only:, own: false)
    createj model: @model, params: params, only: only, own: own
  end

  def updatej(model:, p:, params:, only:, own: false)
    respondj do
      instance = model.find(p[:id])
      @instance = instance
      allow(only) do
        if instance.update params
          instance.attributes
        else
          { error: instance.errors.full_messages }
        end
      end
    end
  end

  def updatejm(p:, params:, only:, own: false)
    updatej model: @model, p: p, params: params, only: only, own: own
  end

  def destroyj(model:, params:, only:, own: false)
    respondj do
      instance = model.find(params[:id])
      @instance = instance
      allow(only) do
        instance.destroy
        { deleted: "#{model} #{instance.name or instance.id} has been deleted." }
      end
    end
  end

  def destroyjm(params:, only:, own: false)
    destroyj model: @model, params: params, only: only, own: own
  end

  def reset_error_state
    @internal_server_error = false
  end

  private

  def forbid_caching_signed_in_pages
    response.headers["Cache-Control"] = "no-store" if Current.session
  end

  def require_unexpired_password
    return unless authenticated? && current_user&.password_expired?
    respond_to do |format|
      format.json do
        render json: { error: "Your password has expired. Choose a new one to continue.", password_expired: true },
               status: :forbidden
      end
      format.any { redirect_to edit_account_password_path }
    end
  end

  def require_mfa_enrollment
    return unless authenticated? && current_user&.mfa_setup_required?
    respond_to do |format|
      format.json do
        render json: { error: "Set up two-step sign-in to continue.", mfa_setup_required: true }, status: :forbidden
      end
      format.any { redirect_to account_mfa_path }
    end
  end

  # Who may do what with one kit. The roles here are the ones task_admin? and
  # friends check, but taken from the kit rather than from params[:id], so they
  # can't be satisfied by naming some other task.
  #
  # Holding a kit: it's assigned to you, by user_id or by your task user's
  # kit_oid (orderly assignment can leave user_id empty).
  def kit_holder?(kit)
    kit.user_id == current_user.id ||
      TaskUser.exists?(task_id: kit.task_id, user_id: current_user.id, kit_oid: kit.uid)
  end

  # Administering a kit: task admin of its task, admin or owner of its project,
  # or portal manager (which includes admins).
  def kit_task_admin?(kit)
    task_admin_of?(kit.task)
  end

  def task_admin_of?(task)
    return false unless task
    portal_manager? || task.admin?(current_user) ||
      !!task.project&.admin?(current_user) || !!task.project&.owner?(current_user)
  end

  # Reading a kit (transcript, annotation log, audio): its holder, an admin of
  # it, or a project manager, whose role is elevated read access (USER_GUIDE §1).
  def kit_reader?(kit)
    !!kit && (kit_holder?(kit) || project_manager? || kit_task_admin?(kit))
  end

  def deny_json(message = "Permission denied.")
    render json: { error: refused(message) }, status: :forbidden
  end

  # Every refusal goes through here, so that each is in the security log: who
  # asked, for what, and what they were told. Returns the message, to be used in
  # place of it: flash[:error] = refused("You must be …").
  #
  # Not for a request that merely can't be done (a bad name, a missing file), and
  # only for someone signed in: anyone else is sent to sign in, not refused.
  def refused(message = "Permission denied.")
    if current_user
      details = { method: request.request_method, path: request.path.truncate(200), reason: message.truncate(200) }
      audit("access.refused", user: current_user, **details) unless refused_lately?(details)
    end
    message
  end

  # Once is enough for someone, or a page of ours, asking the same thing over and
  # over. Trying many different things is what's worth seeing, and still shows.
  def refused_lately?(details)
    SecurityEvent.where(event: "access.refused", user_id: current_user.id, created_at: 10.minutes.ago..)
                 .any? { |e| e.details == details.stringify_keys }
  end

end
