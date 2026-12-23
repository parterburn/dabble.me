# frozen_string_literal: true

class ImportSevenFiftyWordsJob < ImportUploadJob
  SOURCE = "750 Words"
  IMPORTER = SevenFiftyWordsImporter
  EXPORT_NAME = "a text export from 750 Words"
end
