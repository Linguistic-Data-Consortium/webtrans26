# One project's area of the S3 bucket, as the server reaches it for one user —
# aws/s3_project_prefixes.md.
#
# The browser never holds AWS credentials. It is given a link: a presigned URL
# that does one thing (read or write) to one file, for a while. The credentials
# that sign it stay here.
#
# Each instance assumes the project-data role afresh, with a session policy
# narrowed to this project and this kind of access. A link dies with the
# credentials that signed it, however long it says it lasts, so a session shared
# between requests would hand out links with whatever time it had left. The
# session is named for the user, which is how S3's own logs say who.
#
# Nothing here decides whether the user may. S3LinksController does.
class ProjectS3
  # As long as a role assumed from another role may last. An <audio> element
  # streams from its link with range requests for as long as the page is open,
  # so a read link gets all of it.
  SESSION = 1.hour
  READ_LINK = 1.hour
  # Long enough to start an upload. S3 checks the time when a request begins, so
  # a large file may take longer than this to arrive.
  WRITE_LINK = 15.minutes

  # A wrapper (KitS3Files) is a few lines of JSON. This is only so that naming
  # a recording as one can't pull it all into memory.
  JSON_LIMIT = 1.megabyte

  def self.region
    ENV["AWS_REGION"].presence || Aws.config[:region]
  end

  # The region is checked with the rest: the SDK raises MissingRegionError
  # before the role is ever named.
  def self.configured?
    x = Rails.application.config.x
    x.s3_bucket.present? && x.s3_role_arn.present? && region.present?
  end

  # What every link to the bucket starts with, for the page's policy to allow, or
  # nil when there is no bucket. Taken from a link rather than put together here:
  # whether the bucket is in the host name or the path depends on the bucket and
  # the region, and it has to be whatever the links really use.
  def self.address
    return unless configured?
    settings = [ Rails.application.config.x.s3_bucket, region, Aws.config[:s3] ]
    return @address.last if @address&.first == settings

    client = Aws::S3::Client.new(region: region, credentials: Aws::Credentials.new("none", "none"))
    link = Aws::S3::Presigner.new(client: client).presigned_url(:get_object, bucket: settings.first, key: "-")
    @address = [ settings, link.split("?").first.delete_suffix("-") ]
    @address.last
  end

  # The path under a project's prefix that an s3:// source names, or nil when it
  # isn't one. Everything after s3:// is the path; there is one bucket, so
  # nothing in it is a bucket name. lib/ldcjs/s3_source.js tells the same
  # sources apart in the browser.
  #
  # "." and ".." mean nothing to S3, but a browser resolves them before it sends
  # the request, so a link to such a path would ask for a different file.
  def self.path_of(source)
    path = source.to_s.rstrip[%r{\As3://(.+)\z}m, 1]
    path unless path.nil? || path.split("/").intersect?(%w[ . .. ])
  end

  def initialize(project_id, user, access)
    @project_id = Integer(project_id)
    @user = user
    @access = access
  end

  def key(path)
    "#{@project_id}/#{path}"
  end

  def read_link(path)
    link(:get_object, path, READ_LINK)
  end

  def write_link(path)
    link(:put_object, path, WRITE_LINK)
  end

  def json(path)
    body = s3.get_object(bucket: bucket, key: key(path), range: "bytes=0-#{JSON_LIMIT - 1}").body.read
    JSON.parse(body)
  end

  # What a file says about itself: its content type, and the uid some
  # recordings carry in their metadata.
  def describe(path)
    head = s3.head_object(bucket: bucket, key: key(path))
    { content_type: head.content_type, uid: head.metadata["uid"] }
  end

  # "yes", "no", or "unknown" when S3 won't say. A listing rather than a HEAD:
  # S3 answers a HEAD for a missing file with 403 unless the caller may list the
  # whole bucket.
  def exists(path)
    found = s3.list_objects_v2(bucket: bucket, prefix: key(path), max_keys: 1).contents.first
    found&.key == key(path) ? "yes" : "no"
  rescue Aws::S3::Errors::AccessDenied
    "unknown"
  end

  private

  def link(operation, path, lasts)
    url = Aws::S3::Presigner.new(client: s3)
                            .presigned_url(operation, bucket: bucket, key: key(path), expires_in: lasts.to_i)
    { url: url, expires_at: lasts.from_now.iso8601 }
  end

  def bucket
    Rails.application.config.x.s3_bucket
  end

  def s3
    @s3 ||= Aws::S3::Client.new(region: self.class.region, credentials: credentials)
  end

  def credentials
    c = Aws::STS::Client.new(region: self.class.region).assume_role(
      role_arn: Rails.application.config.x.s3_role_arn,
      role_session_name: "u#{@user.id}", # appears in CloudTrail
      policy: S3SessionPolicy.new(@project_id, @access).to_json, # the narrowing
      duration_seconds: SESSION.to_i
    ).credentials
    Aws::Credentials.new(c.access_key_id, c.secret_access_key, c.session_token)
  end
end
