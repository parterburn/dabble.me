# frozen_string_literal: true

require "rails_helper"

RSpec.describe ImportController, type: :controller do
  include_context "has all objects"
  # ActiveJob::TestHelper enables/disables a per-example test adapter via
  # before_setup/after_teardown. Do not also assign ActiveJob::Base.queue_adapter
  # around examples — capturing queue_adapter while the test adapter is active
  # and writing it back leaks TestAdapter into later examples, so deliver_later
  # stops delivering into ActionMailer::Base.deliveries.
  include ActiveJob::TestHelper
  include_context "with export storage"

  def upload(filename, content_type, content: "contents")
    file = Tempfile.new("upload")
    file.write(content)
    file.close
    Rack::Test::UploadedFile.new(file.path, content_type, original_filename: filename)
  end

  describe "PUT #update" do
    {
      "day_one" => [ImportDayOneJob, "Journal.zip", "application/zip"],
      "apple_journal" => [ImportAppleJournalJob, "AppleJournalEntries.zip", "application/zip"],
      "photos" => [ImportPhotosJob, "photos.zip", "application/zip"],
      "text" => [ImportTextJob, "journal.txt", "text/plain"],
      "json" => [ImportJsonJob, "entries.json", "application/json"]
    }.each do |type, (job, filename, content_type)|
      it "stores a #{type} upload and hands the job its key" do
        sign_in paid_user

        put :update, params: { type: type, file: upload(filename, content_type) }

        expect(job).to have_been_enqueued.with(paid_user.id, %r{\Aexports/imports/test/#{type}/})
        expect(ExportStore.new.exist?(enqueued_jobs.last["arguments"].last)).to eq(true)
        expect(response).to redirect_to(entries_path)
        expect(flash[:notice]).to match(/import has started/)
      end

      it "rejects a PDF as a #{type} upload" do
        sign_in paid_user

        put :update, params: { type: type, file: upload("Journal.pdf", "application/pdf") }

        expect(response).to redirect_to(import_path(type))
        expect(flash[:alert]).to match(/\AOnly \./)
        expect(job).not_to have_been_enqueued
      end
    end

    it "takes pasted text when no file is chosen" do
      sign_in paid_user

      put :update, params: { type: "text", text: "2014-10-02\n\nHello" }

      expect(ImportTextJob).to have_been_enqueued.with(paid_user.id, %r{\Aexports/imports/test/text/})
    end

    it "asks for something to import when the text form is empty" do
      sign_in paid_user

      put :update, params: { type: "text", text: "" }

      expect(response).to redirect_to(import_path("text"))
      expect(flash[:alert]).to match(/Nothing to import/)
    end

    it "is for PRO members" do
      sign_in user

      put :update, params: { type: "apple_journal", file: upload("a.zip", "application/zip") }

      expect(response).to redirect_to(import_path)
      expect(ImportAppleJournalJob).not_to have_been_enqueued
    end

    it "sends an unknown type back to the chooser" do
      sign_in paid_user

      put :update, params: { type: "ahhlife" }

      expect(response).to redirect_to(import_path)
    end
  end

  describe "GET #show" do
    render_views

    before { sign_in paid_user }

    it "leads old links for closed services to the format that reads their exports" do
      { "ohlife" => "text", "trailmix" => "json", "ahhlife" => nil }.each do |old, format|
        get :show, params: { type: old }
        expect(response).to redirect_to(import_path(format))
      end
    end

    it "shows a form for every type" do
      described_class::JOBS.each_key do |type|
        get :show, params: { type: type }
        expect(response.body).to include(%(action="#{import_process_path(type)}"))
      end
    end

    it "offers an email to request an app" do
      get :show

      link = Nokogiri::HTML5(response.body).at_css("a[href^='mailto:hello@']")
      expect(link.text).to include("Request an app")
      expect(link["href"]).to include("?subject=Import%20request&body=I%27d%20like%20to%20import")
      expect(link["href"]).to include("%0D%0A")
    end
  end
end
