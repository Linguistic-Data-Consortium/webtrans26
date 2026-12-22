# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc
]

# What people write. An edit in the transcription tool arrives as a string of
# JSON in one parameter (AnnotationsController#create), so filtering that one
# keeps transcripts out of the log; the annotation log in the database is the
# record of them. Comments are what someone said about a kit, a project or a
# task.
Rails.application.config.filter_parameters += [ :json, :comment ]

# Active Job writes a job's arguments to the log when it is queued and again when
# it runs. For an emailed invitation one of them is the link that signs the
# person in, so whoever read the log could have used it first.
ActiveSupport.on_load(:active_job) { self.log_arguments = false }
