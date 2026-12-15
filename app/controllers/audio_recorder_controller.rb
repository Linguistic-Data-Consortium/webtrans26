# Record from the microphone and save the result as a file on your own
# machine. The page does the whole job in the browser: this action renders it
# and takes no part in the recording, so there is no upload endpoint here and
# nothing to store.
#
# Signed-in only, like the rest of the app. Not because the recording touches
# anything — it does not — but because an open page that asks for microphone
# permission is not something to leave on a public URL.
class AudioRecorderController < ApplicationController
  def show
  end
end
