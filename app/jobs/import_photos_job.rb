# frozen_string_literal: true

class ImportPhotosJob < ImportUploadJob
  SOURCE = "Photos"
  IMPORTER = PhotosImporter
  EXPORT_NAME = "a ZIP of photos with dates in their file names"
  NOUN = "photo"
end
