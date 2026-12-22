class TaskUsersController < ApplicationController
  include AudioSources
  before_action :allow_audio_sources, only: [ :get, :read_only ]

  # before_action :authenticate
  # source_tasks and copy_from_task do their own task_admin? check and render
  # the refusal as JSON, the way create and destroy do — the before_action
  # redirects, which a JSON caller can't read. task_admin2 sets @task for them
  # without redirecting, since task_admin? needs it set first.
  before_action :task_admin, :except => [ :get, :local_audio, :read_only, :create, :destroy, :update,
                                          :source_tasks, :copy_from_task ]
  before_action :task_admin2, :only => [ :source_tasks, :copy_from_task ]

  def show
    respond_to do |format|
      format.json do
        if task_admin? # uses @task
          # Within the task that was checked: ?task_id= can name a task the
          # caller administers while :id names a task user from anywhere.
          tu = @task.task_users.find_by(id: params[:id])
          next render(json: { error: refused('permission denied') }) unless tu
          render json: history(tu)
        else
          render json: { error: refused('permission denied') }
        end
      end
    end
  end

  # The tasks whose members can be copied into this one: the ones the signed-in
  # user administers, which is the same rule that lets them add a member by
  # hand. Carries the member count, so the choice is made knowing the size of
  # it rather than by name alone.
  #
  # GET /task_users/source_tasks?task_id=
  def source_tasks
    respond_to do |format|
      format.json do
        if !task_admin? # uses @task, set by the task_admin before_action
          render json: { error: refused('permission denied') }
        else
          counts = TaskUser.group(:task_id).count
          tasks = administered_tasks.reject { |t| t.id == @task.id }
          render json: tasks.sort_by { |t| [ t.project&.name.to_s, t.name.to_s ] }.map { |t|
            {
              id: t.id, name: t.name, project_name: t.project&.name,
              member_count: counts[t.id] || 0
            }
          }
        end
      end
    end
  end

  # Add every member of another task to this one.
  #
  # Membership only: a user who administers the other task doesn't become an
  # admin here, and their state starts fresh, exactly as if each had been added
  # by hand. Someone already a member is left alone rather than being an error,
  # so the same copy can be run again after the source gains people.
  #
  # POST /task_users/copy_from_task { task_id:, from_task_id: }
  def copy_from_task
    respond_to do |format|
      format.json do
        source = Task.find_by id: params[:from_task_id]
        if !task_admin? # uses @task
          render json: { error: refused('permission denied') }
        elsif source.nil?
          render json: { error: 'no such task' }
        elsif source.id == @task.id
          render json: { error: "#{@task.name} is already this task" }
        elsif !source.admin?(current_user) && !source.project&.admin?(current_user) &&
              !source.project&.owner?(current_user)
          render json: { error: refused("you don't administer #{source.name}") }
        else
          added = []
          skipped = []
          source.users.each do |user|
            if @task.member? user
              skipped << user.name
            else
              @task.users << user
              added << user.name
            end
          end
          render json: {
            ok: "#{added.size} added to #{@task.name} from #{source.name}" \
                "#{skipped.any? ? ", #{skipped.size} already there" : ''}",
            added: added, skipped: skipped
          }
        end
      end
    end
  end

  def create
    respond_to do |format|
      format.json do
        @task = Task.find params[:task_id]
        user = User.find_by id: params[:user_id]
        if !task_admin? # uses @task
          render json: { error: refused('permission denied') }
        elsif user.nil?
          # No user_id in the request (or an unknown one): report it as a normal
          # JSON error rather than raising RecordNotFound and returning a 404
          # the caller can't read.
          render json: { error: 'no such user' }
        elsif @task.member? user
          render json: { error: "#{user.name} is already a member of #{@task.name}" }
        else
          @task.users << user
          render json: { ok: "#{user.name} has been added to #{@task.name}" }
        end
      end
    end
  end

  def destroy
    respond_to do |format|
      format.json do
        tu = TaskUser.find params[:id]
        @task = tu.task
        if task_admin? # uses @task
          @task.delete_user tu.user
          render json: { ok: "#{tu.user_name} has been removed from #{@task.name}" }
        else
          render json: { error: refused('permission denied') }
        end
      end
    end
  end

  def update
    respond_to do |format|
      format.json do
        task_user = TaskUser.find params[:id]
        @task = task_user.task
        if task_admin? # uses @task
          response = []
          if params.has_key? :admin
            task_user.update(admin: params[:admin])
            response << "#{task_user.user_name} #{task_user.admin? ? "has been made" : "is no longer"} an admin of #{task_user.task_name}"
          end
          if params.has_key? :state
            # task_user.update(admin: params[:admin])
            task_user.goto_state params[:state]
            response << "#{task_user.user_name} set to state #{params[:state]}"
          end
          render json: { ok: response.join(',') }
        else
          render json: { error: refused('permission denied') }
        end
      end
    end
  end

  # Read-only viewing of a kit: any kit for task admins and greater, your own
  # otherwise (the done-kits table links here).
  def read_only
    @workflow = Workflow.find params[:id]
    @kit = @workflow.read_only params[:kit_id]
    return redirect_to(root_path, flash: { error: refused("You can't view that kit.") }) unless kit_reader?(@kit)
    @task = @kit.task
    @project = @task.project
    @kit_type = @kit.kit_type
    kit_source_helper
    if (refusal = s3_source_refusal)
      return redirect_to(root_path, flash: { error: refusal })
    end
    render 'workflows/work'
  rescue Workflow::TaskLockError => e
    redirect_to root_path, :flash => {:info => e.to_s}
  rescue Workflow::NoKitError => e
    redirect_to root_path, :flash => {:info => e.to_s}
  end

  # hook into specific workflows
  # 1. changes user's current task
  # 2. calls work method on workflow model
  # 3. renders view based on response from model

  def get
    task_user = TaskUser.find params[:id]
    @task = task_user.task
    @project = @task.project
    @workflow = @task.workflow
    if task_user.user != current_user
      if admin?
        raise Workflow::ReadOnlyError, "read only"
      else
        raise Workflow::WorkError, refused('wrong user')
      end
    end
    raise Workflow::TaskInactiveError, 'inactive' if @task.status == 'inactive'
    original_state = task_user.state
    #set the current_task_user_id if its different than the one being annotated on, set the state to paused for the previous taskuser
    current_user.update_current_task_user task_user
    raise Workflow::WorkError, 'your work is on hold' if task_user.state == 'hold'

    if params[:kit_id]
      @workflow.return_to_kit task_user, params[:kit_id]
    end

    task_user.goto_state 'needs_kit' if task_user.state == nil

    # A local_audio kit is named after a file only the annotator's browser can
    # see, so it can't be made yet. Render the page without one: it asks for
    # the file, then POSTs local_audio below, which makes and assigns the kit.
    if local_audio_kit_needed? task_user
      @task_user = task_user
      @kit_type = @task.kit_type
      render 'workflows/work'
      return
    end

    @kit = @workflow.work task_user

    raise Workflow::KitLockError, refused('wrong user') if @kit.user_id != current_user.id

    @kit_type = @kit.kit_type
    kit_source_helper
    if (refusal = s3_source_refusal)
      return redirect_to(user_path(task_user.user), flash: { info: refusal })
    end
    # raise @kit.inspect
    respond_to do |format|
      format.html #{ render "kit_types/kit_type/#{@kit.kit_type.meta['template']}" }
      format.json { render json: @kit }
    end
    render 'workflows/work'
  rescue Workflow::KitLockError => e
    redirect_to user_path(current_user), :flash => {:info => "Kit #{@kit.uid} is locked. Please try again"}
  rescue Workflow::TaskInactiveError => e
    redirect_to root_path, flash: { error: "That task is inactive." }
  rescue Workflow::ReadOnlyError => e
    redirect_to "/workflows/#{@workflow.id}/read_only/#{task_user.kit_oid}"
  rescue Workflow::TaskLockError => e
    redirect_to user_path(task_user.user), :flash => {:info => "#{e.to_s}... Please try again"}
  rescue Workflow::WorkError => e
    redirect_to user_path(task_user.user), :flash => {:info => "#{e.to_s}... Please try again"}
  rescue Workflow::NoKitError => e
    task_user.goto_state 'needs_kit'
    redirect_to user_path(task_user.user), :flash => {:info => e.to_s}
  rescue Workflow::HoldError => e
    task_user.goto_state 'hold'
    redirect_to user_path(task_user.user), :flash => {:info => e.to_s}
  end
  
  # POST /workflows/:id/work/:workflow_id/local_audio  { name:, size: }
  #
  # The second half of a local_audio GET: the annotator has picked their file,
  # and this makes the OnTheFly kit for it — named local://<name> — and assigns
  # it exactly as the GET would have. Only the name and size come here; the
  # audio stays in the browser. Replies with what the work page would have
  # rendered into window.ldc_work_work, so the page carries on without a
  # reload (a reload would lose the file).
  def local_audio
    task_user = TaskUser.find params[:id]
    @task = task_user.task
    @project = @task.project
    @workflow = @task.workflow
    return render(json: { error: refused('wrong user') }, status: :forbidden) if task_user.user != current_user
    return render(json: { error: 'That task is inactive.' }, status: :unprocessable_entity) if @task.status == 'inactive'
    unless @task.local_audio? && @workflow.name == 'OnTheFly'
      return render(json: { error: 'this task does not take local audio' }, status: :unprocessable_entity)
    end
    # Already holding a kit — a second tab, or a double submit. Reloading
    # brings that kit up and asks for its file.
    unless local_audio_kit_needed? task_user
      return render(json: { error: 'you already have a kit; reload to continue it', reload: true }, status: :conflict)
    end
    name = params[:name].to_s
    if name.empty? || name.include?('/') || name.length > 255
      return render(json: { error: 'that file name cannot be used' }, status: :unprocessable_entity)
    end
    size = params[:size].to_i

    @kit = @workflow.work task_user, local: { name: name, size: size }
    @kit_type = @kit.kit_type
    kit_source_helper
    render json: work_page_data
  rescue Workflow::HoldError => e
    task_user.goto_state 'hold'
    render json: { error: e.to_s }, status: :unprocessable_entity
  rescue Workflow::NoKitError, Workflow::WorkError => e
    render json: { error: e.to_s }, status: :unprocessable_entity
  end

  # What the work page hands the client as window.ldc_work_work. Without a kit
  # (a local_audio kit not made yet) it carries where to ask for one instead.
  def work_page_data
    data = { admin: admin?, project_manager: project_manager?, project_admin: project_admin?,
             task_admin: task_admin?, constraints: @kit_type.constraints,
             # The editor's transcript download (Project#may_download?).
             may_download: @project.may_download?(current_user) }
    # The task's kit type decides as well as the kit's: a member who opened
    # the task before it was given the File Upload or File Download type has a
    # kit of the old type, and should still get the page the task is for.
    # Nothing about that kit stops it holding the records.
    if (tool = @kit_type.file_tool || @task&.kit_type&.file_tool)
      data.merge!(file_tool_data(tool))
    end
    if @kit
      hash = @kit.to_simple_hash
      hash['source']['url'] = url_for @source.file if @source and @source.file
      hash['source']['size'] = @kit.source[:size] if @kit.source[:type] == 'local'
      data[:manifest] = @manifest if @manifest
      data[:initt] = hash
      # Under per-project S3 the client asks S3LinksController for a link to
      # each s3:// file, naming the kit it's for — see lib/ldcjs/s3_source.js.
      # Absent when the mechanism is off, and the client then resolves s3://
      # sources exactly as before.
      data[:s3_project] = { kit_uid: @kit.uid, project_id: s3_project_id } if project_s3_configured?
    else
      data[:local_audio_url] = "/workflows/#{@task_user.id}/work/#{@workflow.id}/local_audio"
    end
    data
  end
  helper_method :work_page_data

  # What the upload or download tool needs beyond the kit (KitType#file_tool):
  # the record so far, where to resume handing out iids, and — for the user's
  # own kit — whether they may do the thing at all. The tool shows the reason
  # rather than failing at S3 or at /kits/all.
  def file_tool_data(tool)
    data = { tool: tool, project_name: @project&.name, task_name: @task&.name,
             file_log: file_log }
    case tool
    when 'upload'
      data[:may_upload] = !!@project&.find_project_user(current_user.id)&.may_write_s3?
      data[:upload_task_set] = @project&.s3_upload_task_id.present?
      data[:upload_types] = UploadLimits::EXTENSIONS
    when 'download'
      # Every task in the project that has transcripts — not the file tools'
      # own tasks, whose kits are logs. Only for someone who may download.
      if @project&.may_download?(current_user)
        done = Kit.where(state: 'done').group(:task_id).count
        data[:tasks] = @project.tasks.includes(kit_type: { node_class: :class_def })
                               .reject { |t| t.kit_type&.file_tool }
                               .sort_by { |t| t.name.to_s }
                               .map { |t| { id: t.id, name: t.name, done_kits: done[t.id] || 0 } }
      end
    end
    data
  end

  # The events recorded in this kit so far, oldest first: one per group, its
  # labels by name. Read from the log through the graph projection, like
  # everything else.
  def file_log
    return { last_iid: 0, records: [] } unless @kit&.tree_id
    graph = @kit.graph_projection
    labels = graph[:labels].group_by { |l| l[:arc_iid] }
    records = graph[:arcs].sort_by { |a| a[:iid] }.map do |arc|
      { iid: arc[:iid], name: arc[:name],
        values: (labels[arc[:iid]] || []).to_h { |l| [ l[:name], l[:value] ] } }
    end
    { last_iid: @kit.last_add_iid, records: records }
  end

  def kit_source_helper
    if @kit.source[:uid]
      @source = Source.where(uid: @kit.source[:uid]).first
    elsif @kit.source[:id]
      @source = Source.where(id: @kit.source[:id]).first
    end
    if @source and @source.file
      @source.update(uid: @source.file.key) if @source.uid.nil?
      @kit.source[:uid] = @source.uid if @kit.source[:uid].nil?
      @manifest ||= {}
      @manifest[:urls] = { @source.uid => url_for(@source.file) }
    end
    @workflow.kit_source_helper @kit, @source, @manifest
    if @manifest and @manifest[:urls]
      @manifest[:urls].keys.each do |k|
        v = @manifest[:urls][k]
        @manifest[:urls][k] = url_for v.file if v.class == Source
      end
    end
    # No Source row: the kit names its audio directly, and the manifest hands
    # that name to the client to resolve — an s3:// url gets signed there, an
    # http one and a path are used as they stand.
    #
    # This used to build "s3" + a bucket read off the task's data set. The
    # data_sets table is gone, so that produced the bare string "s3" for every
    # kit whose source_uid wasn't already an s3:// url, and the tool alerted
    # "missing bucket" with nothing to go on.
    if @kit.source_uid and @source.nil?
      @manifest = { urls: { @kit.source_uid => @kit.source_uid } }
    end
  end
  
  def manifest_helper
    hash = @kit.task.game_variant ? @kit.task.game_variant.meta : {}
    dsid = hash['data_set']
    # dsid = 3
    if dsid
      ds = DataSet.find(dsid)
      if ds.name =~ /aws/
        x = ds.name.sub('aws','json')
        "//ldc-developers.s3.amazonaws.com/#{x}"
      else
        ds.spec.url
      end
    else
      nil
    end
  end

  private

  # The project whose S3 prefix this kit's s3:// source lives under, or nil
  # when it has none. Kit belongs_to :task is optional and tasks.project_id is
  # nullable, so either can be missing.
  def s3_project_id
    @kit&.task&.project_id
  end

  # Why this kit can't be shown under per-project S3, or nil if it can.
  #
  # S3LinksController is what actually refuses the audio. This makes the refusal
  # legible: without it the page renders, the audio request comes back 403, and
  # all anyone sees is an alert to try refreshing.
  # Only s3:// sources the client resolves itself are affected — a Source row
  # is served by this app, and local:// audio never leaves the browser.
  def s3_source_refusal
    return nil unless project_s3_configured?
    return nil unless @source.nil? && @kit&.source_uid.to_s.start_with?('s3://')
    project_id = s3_project_id
    if project_id.nil?
      "This kit's task belongs to no project, so its s3:// audio has nowhere to be found."
    elsif !current_user.s3_read_project_ids.include?(project_id)
      "You are not a member of this kit's project, so you can't read its audio."
    end
  end

  # Whether this visit would make a new kit for a local_audio task — the case
  # where the file has to be picked first. A user returning to a kit
  # (has_kit, paused, ?kit_id=) already has one, named after their file.
  def local_audio_kit_needed?(task_user)
    return false unless @task.local_audio?
    unless @workflow.name == 'OnTheFly'
      raise Workflow::WorkError, 'local audio only works with the OnTheFly workflow'
    end
    %w[needs_kit ok].include? task_user.state
  end

  # Every task the signed-in user administers: the ones they're a task admin
  # of, plus every task in a project they admin or own.
  def administered_tasks
    return [] unless signed_in?
    own = Task.joins(:task_users).where(task_users: { user_id: current_user.id, admin: true })
    projects = Project.all.select { |p| p.admin?(current_user) || p.owner?(current_user) }
    (own.to_a + Task.where(project_id: projects.map(&:id)).to_a).uniq
  end

  def task_admin
    #need to define @task so task_admin? in sessions_helper can work
    #uses the task :id for edit/update and the taskuser :task_id for create_tu/remove_tu
    @task = params[:task_id].nil? ? TaskUser.find(params[:id]).task : Task.find(params[:task_id])
    redirect_to(root_path) unless task_admin?
  end

  def task_admin2
    #need to define @task so task_admin? in sessions_helper can work
    #uses the task :id for edit/update and the taskuser :task_id for create_tu/remove_tu
    @task = params[:task_id].nil? ? TaskUser.find(params[:id]).task : Task.find(params[:task_id])
  end

  # Was: build the tree's node graph from the nodes table and "elaborate" it
  # (attach node classes, types, styles) before serving the kit. There is no
  # such table — the graph is replayed from the annotation log by whoever reads
  # it — so the guard `@kit.tree.tree` has been nil, and this a no-op, since the
  # readers switched over. Kept as an empty hook because both controllers call
  # it on the work-page path and the rescue used to reset the task_user's state.
  def elaborate_root_helper(task_user=nil, original_state='has_kit')
  end

  def history(tu)
    return { ok: [] } if tu.versions.length < 2
    {
      ok: (tu.versions.all[1..-1].map { |x|
        y = YAML.load(x.object, permitted_classes: [Time, ActiveSupport::TimeWithZone, ActiveSupport::TimeZone], aliases: true)
        [
          y['updated_at'],
          (y['state'] || '').ljust(10, ' '),
          (y['kit_oid'] || (' '*24)),
          x.whodunnit
        ].join(' ')
      } + [[tu.updated_at, tu.state, tu.kit_oid].join(' ')] ).join("\n")
    }
  end

end
