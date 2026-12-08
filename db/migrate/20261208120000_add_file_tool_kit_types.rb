class AddFileToolKitTypes < ActiveRecord::Migration[8.1]
  # The FileUpload and FileDownload namespaces and the "File Upload" and
  # "File Download" kit types (KitType::FILE_TOOLS). In a migration as well as
  # db/seeds.rb for the reason AddSameListForEveryoneWorkflow gives: an existing
  # database only gets migrations from bin/docker-entrypoint's db:prepare, so a
  # seed alone would never reach it. Idempotent, so running both is harmless.
  def up
    KitType.reset_column_information
    KitType.seed_file_tools!
  end

  # Left in place: tasks may already use these kit types and kits hold records
  # in their namespaces.
  def down
  end
end
