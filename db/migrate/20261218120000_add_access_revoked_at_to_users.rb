class AddAccessRevokedAtToUsers < ActiveRecord::Migration[8.1]
  # Revoking a one-time sign-in link clears access_digest, which is also what
  # claiming one does — so without this the two are indistinguishable and the
  # invitations list has to call both "used". Recording when it happened is
  # what lets the list say "revoked" instead, and the column doubles as the
  # record of who was cut off and when.
  #
  # Cleared when a new link is minted, so a row that was revoked and reissued
  # reads as outstanding again rather than carrying the old state.
  def change
    add_column :users, :access_revoked_at, :datetime
  end
end
