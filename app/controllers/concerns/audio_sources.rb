# Lets the transcription tool's page load audio from where kits' audio is, by
# adding to its Content-Security-Policy. The rest of the app can reach nothing
# but this site (config/initializers/secure_headers.rb).
#
#   - the project bucket, when there is one: playing s3:// sources, and uploads;
#   - AUDIO_HOSTS, for kits whose source is an http(s) address somewhere else;
#   - the recording Getting started has people try first.
#
# Named one by one. "All of S3" would be no limit at all, since anyone can have a
# bucket to collect things in.
module AudioSources
  extend ActiveSupport::Concern

  DEMO = "https://ldcresearch.s3.us-east-1.amazonaws.com/CarrieFisher.wav"

  private

  def allow_audio_sources
    x = Rails.application.config.x
    audio = [ ProjectS3.address, DEMO, *x.audio_hosts ].compact
    # Fetched, for the waveform, as well as played.
    append_content_security_policy_directives(
      media_src: audio, connect_src: audio + [ x.hlt_endpoint.presence ].compact
    )
  end
end
