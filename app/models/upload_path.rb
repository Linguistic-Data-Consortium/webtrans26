# Where an upload goes under its project's prefix, from the folder the user
# typed and the file's own name. nil when there is nothing usable in them.
#
# work/file_activity.js works out the same path to show before uploading; this
# is the one that counts.
module UploadPath
  # S3's limit on a key, less room for the project id in front.
  MAX_BYTES = 1000

  def self.for(folder, name)
    folder = clean_folder(folder)
    name = clean_name(name)
    return if folder.nil? || name.nil?
    path = [ folder, name ].reject(&:empty?).join("/")
    path if path.bytesize <= MAX_BYTES && !path.match?(/[[:cntrl:]]/)
  end

  # Forward slashes only, and no empty, "." or ".." segments.
  def self.clean_folder(folder)
    parts = folder.to_s.tr("\\", "/").split("/").map(&:strip).reject { |p| p.empty? || p == "." }
    return if parts.include?("..") || (parts.empty? && folder.to_s.strip.present?)
    parts.join("/")
  end
  private_class_method :clean_folder

  # No path, no slashes.
  def self.clean_name(name)
    base = name.to_s.split(%r{[\\/]}).last.to_s.strip
    base unless [ "", ".", ".." ].include?(base)
  end
  private_class_method :clean_name
end
