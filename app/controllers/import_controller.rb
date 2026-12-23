class ImportController < ApplicationController
  JOBS = {
    "day_one" => ImportDayOneJob,
    "apple_journal" => ImportAppleJournalJob,
    "diarium" => ImportDiariumJob,
    "750words" => ImportSevenFiftyWordsJob,
    "text" => ImportTextJob,
    "json" => ImportJsonJob,
    "photos" => ImportPhotosJob
  }.freeze

  # Services that closed and had importers of their own. Their exports go
  # through the format importers, so old links lead there.
  RETIRED_TYPES = { "ohlife" => "text", "trailmix" => "json", "ahhlife" => nil }.freeze

  before_action :authenticate_user!

  def show
    type = params[:type].to_s.downcase
    redirect_to import_path(RETIRED_TYPES[type]) if RETIRED_TYPES.key?(type)
  end

  def update
    if current_user.is_free?
      flash[:alert] = "<a href='#{subscribe_path}' class='alert-link'>Subscribe to PRO</a> to import entries.".html_safe
      redirect_to import_path and return
    end

    type = params[:type].to_s.downcase
    return redirect_to(import_path) unless JOBS.key?(type)

    JOBS[type].perform_later(current_user.id, store_upload(type))
    redirect_to entries_path, notice: "Your import has started. You will receive an email when it is finished."
  rescue ImportUploadStore::Error => e
    redirect_to import_path(type), alert: e.message
  end

  private

  # A text import is a file or, with no file chosen, what was pasted. The paste
  # is named "entry" because logs and Sentry leave that parameter out.
  def store_upload(type)
    if type == "text" && params[:file].blank?
      ImportUploadStore.store_text!(params[:entry].to_s)
    else
      ImportUploadStore.store!(uploaded_file: params[:file], kind: type)
    end
  end
end
