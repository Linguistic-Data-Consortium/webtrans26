# A record of a file someone's browser made and saved, in the security log.
#
# The transcript download in the editor, and the tables' in the dashboard, are
# built by the page from what it already has, so the server never sees them
# unless told. The page tells it here. A page could be made not to, but what it
# had to work from is recorded without it: kits read (kit.viewed) and a task's
# transcripts (transcripts.read).
class DownloadsController < ApplicationController
  WHAT = [ "transcript", "kits table", "sources table" ].freeze

  # POST /downloads  { what:, kit_uid: | task_id: }
  def create
    kit = Kit.find_by(uid: params[:kit_uid].to_s) if params[:kit_uid].present?
    task = kit ? kit.task : Task.find_by(id: params[:task_id])
    return deny_json unless task&.project&.may_download?(current_user)
    return render(json: { error: "what was downloaded?" }, status: :unprocessable_entity) unless WHAT.include?(params[:what])

    audit("file.downloaded", user: current_user, what: params[:what], kit: kit&.uid, task: task.name,
          project: task.project.name)
    render json: { ok: true }
  end
end
