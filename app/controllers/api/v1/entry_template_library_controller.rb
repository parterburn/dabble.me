# frozen_string_literal: true

module Api
  module V1
    # GET /api/v1/entry_template_library: ready-made templates to add in Settings → Entry
    # Templates (EntryTemplateLibrary). Adding one is the app's own copy, saved with the rest
    # through PATCH /api/v1/app_settings.
    class EntryTemplateLibraryController < BaseController
      def index
        render json: { templates: EntryTemplateLibrary.all.map(&:as_json) }
      end
    end
  end
end
