# frozen_string_literal: true

class ImportTextJob < ImportUploadJob
  SOURCE = "Plain text"
  IMPORTER = PlainTextImporter
  EXPORT_NAME = "each entry's date on its own line, like 2014-10-02"
end
