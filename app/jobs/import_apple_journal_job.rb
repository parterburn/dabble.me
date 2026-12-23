# frozen_string_literal: true

class ImportAppleJournalJob < ZipImportJob
  SOURCE = "Apple Journal"
  IMPORTER = AppleJournalImporter
  EXPORT_NAME = "the AppleJournalEntries ZIP from Apple Journal (not a PDF)"
end
