# frozen_string_literal: true

class ImportDiariumJob < ImportUploadJob
  SOURCE = "Diarium"
  IMPORTER = DiariumImporter
  EXPORT_NAME = "a JSON export from Diarium"
end
