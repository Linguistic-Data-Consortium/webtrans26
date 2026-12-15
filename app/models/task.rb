# == Schema Information
#
# Table name: tasks
#
#  id                     :integer          not null, primary key
#  name                   :string(255)
#  project_id             :integer
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  node_class_id          :integer
#  workflow_id            :integer
#  help                   :text
#  help_video             :string(255)
#  per_person_kit_limit   :integer
#  kit_type_id            :integer
#  check_count            :integer
#  lock_user_id           :integer
#  token_counting_method  :text
#  status                 :string           limit 255, default 'active'
#  language_id            :integer
#  task_type_id           :integer
#  deadline               :datetime
#  cref_id                :integer
#  fund_id                :integer
#  game_variant_id        :bigint
#  meta                   :text
#  data_set_id            :integer

class Task < ActiveRecord::Base
  # attr_accessible :name, :workflow_id, :help, :kit_type_id, :per_person_kit_limit, :check_count, :lock_user_id

  validates( :name, :presence => true, :uniqueness => { :case_sensitive => false })
  # Names were once joined into filesystem paths; keep them unable to be one.
  validates :name, format: { without: %r{[/\\]|\.\.|[[:cntrl:]]}, message: "can't contain slashes, '..' or control characters" }
  serialize :meta, type: Hash
  has_many :task_users, :dependent => :destroy
  has_many :users, :through => :task_users
  belongs_to :data_set, optional: true

  belongs_to :project
  belongs_to :workflow
  belongs_to :kit_type
  belongs_to :data_set, optional: true

  has_many :kits
  # The documents every user of this task is given, when its workflow is
  # SameListForEveryone. Empty for every other workflow, which ignores it.
  has_many :task_docids, -> { in_order }, dependent: :delete_all

  # That list, as docids.
  def docid_list = task_docids.pluck(:docid)

  delegate :name, :users, :to => :project, :prefix => true
  delegate :name, :user_states, :to => :workflow, :prefix => true
  delegate :composite_name, :meta, :to => :kit_type, :prefix => true


  def self.recent
    order("created_at DESC limit 200")
  end

  #returns whether a user is a member of the task
  def member?(user)
    task_users.find_by_user_id(user.id)
  end

  #function that returns whether a user is admin of the task
  def admin?(user)
    tuser = find_task_user(user.id)
    !tuser.nil? ? tuser.admin? : false
  end

  #returns the task user object for a user
  def find_task_user(user_id)
    task_users.find_by_user_id(user_id)
  end

  #function that allows the deleting of a user from a task
  # Destroyed, not deleted, so the membership's callbacks run (the security
  # log records the removal).
  def delete_user(user)
    task_users.where(user_id: user.id).destroy_all
  end

  def name_with_project
    "#{id} - #{project.name} - #{name}"
  end

  #returns a list of all the users not in the task but in the project
  def other_users_in_project
    userids = userid_hash
    not_in_task = Array.new
    project_users.each do |user|
      not_in_task << user if !userids.include?(user.id)
    end
    not_in_task
  end

  #hash of user ids to assist with users not in task creation, allowing for faster lookups
  def userid_hash
    userids = Hash.new
    users.each do |user|
      userids[user.id] = user.id
    end
    userids
  end

  #this gets all the floating kits associated with a task (any kits that are in the assigned state, but no user has them assigned)
  def floating_kits
    floating = Array.new
    Kit.assigned_by_task(id).each do |kit|
      taskuser = TaskUser.kit_taskuser(kit.uid).first
      if !taskuser || !User.exists?(taskuser.user_id)
        floating << kit
      end
    end
    floating
  end

  # Every kit in this task, snapshotted into graph_nodes / graph_arcs /
  # graph_labels and handed back as rows — what /projects/:id/tasks/:id/graph
  # draws.
  #
  # Kit#graph_snapshot is the same call the waveform's Graph button makes, one
  # kit at a time; this is that over the whole task, so the drawing is of the
  # log as it stands rather than of whatever the last snapshot happened to
  # leave behind. A kit nobody has opened has no tree and so no rows — it's
  # reported in `skipped` rather than dropped silently, because "this task has
  # forty kits and I can see six" should have an answer on the page.
  #
  # `limit` bounds how many kits are snapshotted in one request. Snapshotting
  # replays every annotation of every kit, so an unbounded task can outrun the
  # request; when the bound bites, `truncated` says by how much and the page
  # says so too.
  def graph_snapshot(limit: nil, rebuild: false)
    scope = kits.order(:id)
    total = scope.count
    selected = (limit ? scope.limit(limit) : scope).to_a

    # A kit whose rows were replayed after its newest annotation has nothing to
    # gain from replaying them again, and a task is mostly kits nobody has
    # touched since the last visit. Asked for all of them at once — four
    # queries, not four per kit — because the point is to save work.
    current = rebuild ? {} : Kit.graph_current_by_tree(selected.map(&:tree_id))

    skipped = 0
    reused = 0
    blocks = selected.map do |kit|
      if kit.tree_id.nil?
        skipped += 1
        next
      end
      if current[kit.tree_id]
        reused += 1
        rows = kit.graph_rows
      else
        rows = kit.graph_snapshot
      end
      {
        kit_id: kit.id,
        uid: kit.uid,
        docid: kit.source_uid,
        user: kit.user&.name,
        state: kit.state,
        nodes: rows[:nodes],
        arcs: rows[:arcs],
        labels: rows[:labels]
      }
    end.compact

    {
      task_id: id,
      task_name: name,
      project_id: project_id,
      project_name: project_name,
      kits: blocks,
      kit_count: total,
      unopened: skipped,
      reused: reused,
      truncated: (limit && total > limit ? total - limit : 0)
    }
  end

  #for kit types like audit2 where the available kits require a complex method to determine
  def available_kits
    kit_type.respond_to?('available_kits') ? kit_type.available_kits(id) : nil
  end

  #this returns whether there are kits available to work on
  def kits_available?
    avail = false
    if !available_kits.nil?
      avail = true if available_kits.count > 0
    elsif workflow.class == Workflows::OnTheFly
      avail = true
    else
      avail = true if unassigned_kits.count > 0
    end
    avail
  end

  #this returns whether the count of available kits
  def available_kit_count
    avail = 0
    if !available_kits.nil?
      avail = available_kits.count
    else
      avail = unassigned_kits.count
    end
    avail
  end

  #this returns the unassigned kits for the task
  def unassigned_kits
    Kit.unassigned_by_task(id)
  end

  def create_default_kit
    kit = Kit.new
    kit.task_id = id
    kit.kit_type_id = kit_type_id
    kit.state = 'unassigned'
    kit.save!
    kit
  end

  def use_default_doc(kit)
    docid = meta['docid']
    if docid
      # km = KitValue.where(kit_id: @kit.id, key: :source_uid).first_or_create
      # km.update(value: docid) if km.value.nil?
      kit.source = { uid: docid, id: docid, type: 'document' }
      kit.source_uid = docid
      kit.save!
    end
  end

  # `local`, when given, is audio the annotator picked on their own computer
  # ({ name:, size: }) for a kit type carrying local_audio. The kit names it
  # local://<name> in place of the task's docid; the file itself never comes
  # here, and the size is kept so a re-pick after a reload can be checked.
  def create_default_kit_with_default_doc(local: nil)
    kit = create_default_kit
    if local
      use_local_doc kit, local
    else
      use_default_doc kit
    end
    kit
  end

  LOCAL_AUDIO_PREFIX = 'local://'

  def use_local_doc(kit, local)
    docid = "#{LOCAL_AUDIO_PREFIX}#{local[:name]}"
    kit.source = { uid: docid, id: docid, type: 'local', size: local[:size] }
    kit.source_uid = docid
    kit.save!
  end

  # Give this task the File Upload or File Download page (KitType::FILE_TOOLS),
  # as Make Upload Task / Make Download Task do on the way to making it the
  # project's upload or download task: that kit type, and the OnTheFly workflow
  # that gives each member a kit of their own. +tool+ is "upload" or "download".
  #
  # Not on a task that already holds transcription work. Its kits would stop
  # opening in the transcription tool, which is not what choosing who may
  # upload or download should do; it says :kept and changes nothing, and the
  # kit type can still be changed by hand. Returns :already, :set or :kept.
  def use_file_tool!(tool)
    return :already if kit_type&.file_tool == tool && workflow&.name == "OnTheFly"
    return :kept if holds_transcription_work?
    spec = KitType::FILE_TOOLS.values.find { |v| v[:tool] == tool } or raise ArgumentError, "no file tool #{tool}"
    update!(kit_type: KitType.find_by!(name: spec[:kit_type]), workflow: Workflow.find_by!(name: "OnTheFly"))
    :set
  end

  # Anything annotated in this task under a kit type that isn't a file tool.
  def holds_transcription_work?
    return false if kit_type&.file_tool
    Annotation.where(task_id: id, message: %w[add change]).exists?
  end

  def local_audio?
    kit_type&.constraints&.key?('local_audio') || false
  end
  
  def all_transcripts
    task_id = id
    q = "
      SELECT
        kits.uid,
        kits.source_uid as docid,
        kits.done_comment,
        segments.iid,
        segments.btime as beg,
        segments.etime as e, -- not sure if end is allowed here
        segments.text,
        segments.speaker,
        sections.name as section
      FROM kits
      LEFT JOIN segments ON segments.tree_id = kits.tree_id
      LEFT JOIN sections ON sections.tree_id = kits.tree_id
        AND segments.btime >= sections.btime AND segments.etime <= sections.etime
      WHERE kits.task_id = #{task_id} and kits.state = 'done'
      ORDER BY uid, beg, segments.iid
    "
    o = []
    last_uid = nil
    trs = nil
    Task.connection.execute(q).each do |x|
      if x["uid"] != last_uid
        trs = {kit_uid: x["uid"], segments: []}
        o << trs
        last_uid = x["uid"]
      end
      x["end"] = x["e"]
      o[-1][:segments] << x
    end
    o
  end

end
