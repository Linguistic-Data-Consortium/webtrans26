# The session policy for one S3 session — aws/s3_project_prefixes.md.
#
# ProjectS3 assumes one role whose own policy reads and writes the whole
# bucket, and passes this document as the session policy. The effective
# permission is the intersection, so this is the actual grant and the role is
# only the ceiling: a mistake here can narrow access further, never widen it
# past the role.
#
# One project, and reading or writing it, never both. The session never leaves
# the server; what does is a link signed with it, and a link can do no more
# than the session that signed it.
#
# It stops at the project's prefix rather than naming the one file. The
# signature already binds a link to its file, and a policy document can't hold
# every character a file name can.
#
# A plain object so the document can be asserted as data without a network
# call.
class S3SessionPolicy
  attr_reader :bucket, :project_id, :access

  def initialize(project_id, access, bucket: Rails.application.config.x.s3_bucket)
    raise ArgumentError, "no such access: #{access.inspect}" unless %i[ read write ].include?(access)
    @bucket = bucket
    # Integer() before anything reaches an ARN. It comes from the database, not
    # the request, but interpolating an uncast value into a policy document is
    # the shape of an injection and this rules it out for the price of a call.
    @project_id = Integer(project_id)
    @access = access
  end

  def to_h
    { Version: "2012-10-17", Statement: access == :read ? [ read ] : [ write, list ] }
  end

  def to_json(*)
    to_h.to_json
  end

  private

  def read
    { Sid: "Read", Effect: "Allow", Action: [ "s3:GetObject" ], Resource: objects }
  end

  # No s3:DeleteObject. Writers who may not delete is the stricter reading, and
  # the spec leaves it open.
  def write
    { Sid: "Write", Effect: "Allow", Action: [ "s3:PutObject" ], Resource: objects }
  end

  # For saying whether an upload replaces a file. ListBucket is a bucket-level
  # action, so it is scoped by a condition on the prefix rather than by the
  # resource. Without the condition this would list the whole bucket.
  def list
    { Sid: "List", Effect: "Allow", Action: [ "s3:ListBucket" ],
      Resource: "arn:aws:s3:::#{bucket}",
      Condition: { StringLike: { "s3:prefix" => [ "#{project_id}/*" ] } } }
  end

  def objects
    "arn:aws:s3:::#{bucket}/#{project_id}/*"
  end
end
