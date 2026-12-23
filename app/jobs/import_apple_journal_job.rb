# frozen_string_literal: true

class ImportAppleJournalJob < ImportUploadJob
  SOURCE = "Apple Journal"
  IMPORTER = AppleJournalImporter
  EXPORT_NAME = "the AppleJournalEntries ZIP from Apple Journal (not a PDF)"
end
