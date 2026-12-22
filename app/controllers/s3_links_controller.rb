# Links to files in a project's S3 area — aws/s3_project_prefixes.md.
#
# The browser reads and writes S3 directly, but only through links made here,
# one file at a time, each after a check that this user may do this to this
# file. The AWS credentials behind them never leave the server (ProjectS3).
#
# Both actions take the kit the user has open and work out the rest: the
# bucket, the project and the key come from configuration and the database,
# never from the request.
class S3LinksController < ApplicationController
  before_action :require_project_s3
  before_action :set_kit

  # Not all of these are ServiceErrors: a server with no AWS credentials at all
  # fails before it reaches AWS.
  rescue_from Aws::Errors::ServiceError, Aws::Errors::MissingCredentialsError,
              Seahorse::Client::NetworkingError do |e|
    Rails.logger.error("s3_link user=#{current_user&.id} kit=#{@kit&.uid} failed: #{e.class}: #{e.message}")
    render json: { error: "Could not get a link to S3" }, status: :bad_gateway
  end
  # After the general one: the last handler that matches is the one used.
  rescue_from Aws::S3::Errors::NoSuchKey do
    render json: { error: "That file isn't in the project's S3 area." }, status: :not_found
  end

  # POST /s3_links/audio  { kit_uid:, source:, describe: }
  #
  # A link to read one of the kit's own files: its audio, or the wrapper or
  # transcript that comes with it (KitS3Files). +describe+ adds the file's
  # content type and the uid in its metadata.
  #
  # Reading the kit isn't enough by itself: files follow project membership,
  # for administrators too (USER_GUIDE §1).
  def audio
    return deny_json unless kit_reader?(@kit)
    unless current_user.s3_read_project_ids.include?(@project_id)
      return deny_json("You are not a member of this kit's project, so you can't read its audio.")
    end

    s3 = ProjectS3.new(@project_id, current_user, :read)
    path = KitS3Files.new(@kit, s3).path_of(params[:source])
    return deny_json("That isn't one of this kit's files.") if path.nil?

    link = s3.read_link(path)
    link = link.merge(s3.describe(path)) if params[:describe]
    log "read"
    render json: link
  rescue JSON::ParserError
    render json: { error: "This kit's source isn't readable JSON." }, status: :unprocessable_entity
  end

  # POST /s3_links/upload  { kit_uid:, folder:, name:, size: }
  #
  # A link to write one file, for a member of the project's upload task
  # (ProjectUser#may_write_s3?), from the kit that will hold the record of it.
  # Says where the file will be, and whether one is there already.
  def upload
    unless kit_holder?(@kit) && current_user.s3_write_project_ids.include?(@project_id)
      return deny_json("You may not upload to this project.")
    end
    if (problem = UploadLimits.problem_with(params[:name], params[:size]))
      return render json: { error: problem }, status: :unprocessable_entity
    end
    path = UploadPath.for(params[:folder], params[:name])
    if path.nil?
      return render json: { error: "That folder or file name can't be used." }, status: :unprocessable_entity
    end

    s3 = ProjectS3.new(@project_id, current_user, :write)
    link = s3.write_link(path)
    exists = s3.exists(path)
    log "write"
    # The page keeps its own record of how it went, in the kit. This one doesn't
    # depend on the page.
    audit("file.upload_link", user: current_user, project: @kit.task.project.name, file: path, replaces: exists)
    render json: link.merge(path: path, key: s3.key(path), exists: exists)
  end

  private

  def require_project_s3
    return if ProjectS3.configured?
    render json: { error: "Per-project S3 is not configured on this server" }, status: :service_unavailable
  end

  def set_kit
    @kit = Kit.find_by(uid: params[:kit_uid].to_s)
    @project_id = @kit&.task&.project_id
    deny_json if @project_id.nil?
  end

  def log(access)
    Rails.logger.info("s3_link user=#{current_user.id} kit=#{@kit.uid} project=#{@project_id} access=#{access}")
  end
end
