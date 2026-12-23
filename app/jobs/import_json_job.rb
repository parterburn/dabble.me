# frozen_string_literal: true

class ImportJsonJob < ImportUploadJob
  SOURCE = "JSON"
  IMPORTER = JsonImporter
  EXPORT_NAME = "a JSON list of entries, each with a date and a body"
end
