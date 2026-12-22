# What may be uploaded to a project's S3 area: recordings and transcripts, which
# is what the app has a use for.
#
# By the file's name. What is in it isn't looked at: it goes from the browser
# straight to S3, is never opened or run here, and is only ever given back to
# members of the project.
module UploadLimits
  AUDIO = %w[ wav flac mp3 m4a aac ogg oga opus webm aif aiff au sph ].freeze
  # Plain text and tables, subtitles, and what the common transcription tools
  # save: ELAN, Praat, Transcriber, and the NIST formats. JSON is also a kit's
  # wrapper (KitS3Files).
  TRANSCRIPTS = %w[ json jsonl tsv tdf csv txt srt vtt eaf textgrid trs stm ctm rttm ].freeze
  EXTENSIONS = (AUDIO + TRANSCRIPTS).freeze

  # The most S3 takes in a single request, which is how files are sent. S3 holds
  # to it too, whatever size the page says a file is.
  MAX_BYTES = 5.gigabytes

  # Why a file may not be uploaded, or nil when it may.
  def self.problem_with(name, size)
    # Not File.extname, which raises on a name with a null in it.
    extension = name.to_s[%r{[^/\\]\.([^./\\]+)\z}, 1].to_s.downcase
    size = Integer(size, exception: false)
    if EXTENSIONS.exclude?(extension)
      "Only audio, transcript and JSON files can be uploaded, not #{extension.present? ? ".#{extension.truncate(20)}" : "a file with no extension"}."
    elsif size.nil? || size.negative?
      "The size of the file is missing."
    elsif size > MAX_BYTES
      "The file is too big: the most is #{MAX_BYTES / 1.gigabyte} GB."
    end
  end
end
