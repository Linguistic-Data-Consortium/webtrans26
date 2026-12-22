# Which s3:// files a kit is made of, so that being able to read a kit gets you
# its files and nothing else in the project.
#
# Usually one: the kit's source. A source can also be a wrapper, a small .json
# file naming the audio and a transcript to start from, and then the files it
# names are the kit's too. Those are read here, from the file itself, because
# the browser asking for one is not evidence that the kit has it.
#
# The names are the ones app/javascript/work/init.js looks for.
class KitS3Files
  NAMED_BY_A_WRAPPER = %w[ wav tsv tdf sad_with_aws ].freeze

  # +s3+ is a ProjectS3 that may read the kit's project.
  def initialize(kit, s3)
    @kit = kit
    @s3 = s3
  end

  # The path of +source+ under the project's prefix, or nil when it isn't one of
  # this kit's files.
  def path_of(source)
    path = ProjectS3.path_of(source)
    path if path && (own.include?(path) || wrapped.include?(path))
  end

  private

  def own
    @own ||= [ @kit.source_uid, *@kit.source.values_at(:uid, :id) ].filter_map { |s| ProjectS3.path_of(s) }.uniq
  end

  def wrapped
    @wrapped ||= own.grep(/\.json\z/).flat_map do |path|
      named = @s3.json(path)
      next [] unless named.is_a?(Hash)
      [ *named.values_at(*NAMED_BY_A_WRAPPER), *Array(named["channels"]) ]
        .grep(String).filter_map { |s| ProjectS3.path_of(s) }
    end
  end
end
