# frozen_string_literal: true

class ImportDayOneJob < ZipImportJob
  SOURCE = "Day One"
  IMPORTER = DayOneImporter
  EXPORT_NAME = "a Day One JSON ZIP export"
end
