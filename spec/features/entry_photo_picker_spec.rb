# frozen_string_literal: true

require "rails_helper"
require "base64"

# Drives the photo field on the new and edit entry forms in Chrome.
RSpec.describe "Entry photo picker", type: :feature, js: true do
  include_context "has all objects"

  PNG_1PX = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")

  around do |example|
    Dir.mktmpdir do |dir|
      @photo_dir = dir
      example.run
    end
  end

  def photo_files(count, prefix: "photo")
    Array.new(count) do |i|
      path = File.join(@photo_dir, "#{prefix}-#{i + 1}.png")
      File.binwrite(path, PNG_1PX)
      path
    end
  end

  def thumbnails
    all(".photo-picker__thumb")
  end

  def selected_file_names
    page.evaluate_script("Array.prototype.map.call(document.getElementById('entry_image').files, function(f) { return f.name; })")
  end

  def with_phone
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 390, height: 844, deviceScaleFactor: 1, mobile: true)
    yield
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  def write_body(text)
    page.execute_script("$('#entry_entry').summernote('code', #{text.to_json})")
  end

  before { sign_in paid_user }

  describe "new entry" do
    it "shows a drop zone instead of labels" do
      visit new_entry_path(day: 40.days.ago.to_date.iso8601)

      expect(page).to have_css(".photo-picker__drop", text: "Add photos")
      # Date and Entry keep labels for screen readers only; the photo field has none.
      expect(page).to have_css("label.sr-only[for='entry_date']", visible: :all)
      expect(page).to have_css("label.sr-only[for='entry_entry']", visible: :all)
      expect(page).to have_no_css("label:not(.sr-only)", text: /\A(Date|Entry|Photo)\z/, visible: :all)
    end

    it "takes photos dropped on the words or pasted into them" do
      visit new_entry_path(day: 40.days.ago.to_date.iso8601)
      expect(page).to have_content("Or drop them anywhere on the page.")

      %w[drop paste].each_with_index do |type, index|
        page.execute_script(<<~JS, type)
          var files = new DataTransfer();
          files.items.add(new File(["x"], arguments[0] + ".png", { type: "image/png" }));
          var event = arguments[0] === "drop" ? new DragEvent("drop", { dataTransfer: files, bubbles: true, cancelable: true })
            : new ClipboardEvent("paste", { clipboardData: files, bubbles: true, cancelable: true });
          document.querySelector(".note-editable").dispatchEvent(event);
        JS
        expect(page).to have_css(".photo-picker__thumb", count: index + 1)
      end
      expect(selected_file_names).to eq(["drop.png", "paste.png"])
      expect(page).to have_no_css(".note-editable img", visible: :all)
    end

    it "keeps the name of the button for screen readers on a phone" do
      with_phone do
        visit new_entry_path(day: 40.days.ago.to_date.iso8601)

        expect(page).to have_css("label.photo-picker__drop[for='entry_image'] .photo-picker__title", text: "Add photos", visible: :all)
        expect(page).to have_no_css(".photo-picker__hint", visible: true)
      end
    end

    it "previews chosen photos, removes one, and uploads the rest" do
      received = []
      allow_any_instance_of(EntriesController).to receive(:collage_from_attachments) do |_controller, attachments|
        received.concat(attachments.map(&:original_filename))
        []
      end
      allow(ImageCollageJob).to receive(:perform_later)

      visit new_entry_path(day: 40.days.ago.to_date.iso8601)
      attach_file "entry_image", photo_files(3), make_visible: true

      expect(page).to have_css(".photo-picker__thumb", count: 3)
      expect(page).to have_css(".photo-picker__hint", text: "3 of #{CollageGenerator::MAX_IMAGES}")

      thumbnails[1].find(".photo-picker__remove").click

      expect(page).to have_css(".photo-picker__thumb", count: 2)
      expect(page).to have_css(".photo-picker__hint", text: "2 of #{CollageGenerator::MAX_IMAGES}. Drop more anywhere on the page.")
      expect(selected_file_names).to eq(["photo-1.png", "photo-3.png"])

      write_body("<p>Pictures from the weekend.</p>")
      click_button "Save"

      expect(page).to have_content("Entry created successfully")
      expect(received).to eq(["photo-1.png", "photo-3.png"])
    end

    it "keeps photos up to the limit and explains what it skipped" do
      max = CollageGenerator::MAX_IMAGES
      visit new_entry_path(day: 40.days.ago.to_date.iso8601)

      attach_file "entry_image", photo_files(max + 1), make_visible: true

      expect(page).to have_css(".photo-picker__thumb", count: max)
      expect(page).to have_css(".j-photo-message", text: "You can add up to #{max} photos, so 1 photo didn't fit.")
      expect(page).to have_no_css(".photo-picker__drop", visible: true)
      expect(selected_file_names.size).to eq(max)

      thumbnails.first.find(".photo-picker__remove").click
      expect(page).to have_css(".photo-picker__drop", text: "Add photos")
    end

    it "adds to the photos already chosen instead of replacing them" do
      visit new_entry_path(day: 40.days.ago.to_date.iso8601)

      attach_file "entry_image", photo_files(2, prefix: "first"), make_visible: true
      expect(page).to have_css(".photo-picker__thumb", count: 2)
      attach_file "entry_image", photo_files(1, prefix: "second"), make_visible: true

      expect(page).to have_css(".photo-picker__thumb", count: 3)
      expect(selected_file_names).to eq(["first-1.png", "first-2.png", "second-1.png"])
    end
  end

  describe "editing an entry with a photo" do
    before do
      paid_entry.update_columns(image: "lake.jpg", body: "<p>By the lake.</p>")

      # Keep CarrierWave from calling S3 while the entry is validated and saved.
      allow_any_instance_of(ImageUploader).to receive(:remove!).and_return(true)
      allow_any_instance_of(ImageUploader).to receive(:relocate_between_dates!).and_return(nil)
      allow_any_instance_of(ImageUploader).to receive(:blank?).and_return(false)
      fog_file = instance_double(
        CarrierWave::Storage::Fog::File,
        content_type: "image/jpeg",
        filename: "lake.jpg",
        path: "uploads/test/key/lake.jpg",
        empty?: false,
        exists?: true,
        delete: true,
        size: 10
      )
      allow_any_instance_of(ImageUploader).to receive(:file).and_return(fog_file)
    end

    it "removes the photo from the page with the ×, and from the entry on save" do
      visit edit_entry_path(paid_entry)

      expect(page).to have_css(".j-photo-current img")
      expect(page).to have_no_content("Remove Photo")

      find(".j-photo-remove-current").click

      expect(page).to have_no_css(".j-photo-current", visible: true)
      expect(page).to have_content("Photo will be deleted when you save.")
      expect(page).to have_css(".photo-picker__drop", text: "Add photos")
      expect(find("#entry_remove_image", visible: :all).value).to eq("1")

      click_button "Save"

      expect(page).to have_content("Entry successfully updated!")
      expect(paid_entry.reload[:image]).to be_nil
    end

    it "adds more photos to the one that's there" do
      allow_any_instance_of(EntriesController).to receive(:collage_from_attachments).and_return(["https://x.test/new.jpg"])
      allow(ImageCollageJob).to receive(:perform_later)
      visit edit_entry_path(paid_entry)
      attach_file "entry_image", photo_files(1), make_visible: true
      expect(page).to have_css(".photo-picker__thumb", count: 2)
      click_button "Save"

      expect(page).to have_content("Entry successfully updated!")
      expect(ImageCollageJob).to have_received(:perform_later).with(paid_entry.id, urls: ["https://x.test/new.jpg"])
      expect(paid_entry.reload[:image]).to eq("lake.jpg")
    end

    it "keeps the photo when the removal is undone" do
      visit edit_entry_path(paid_entry)

      find(".j-photo-remove-current").click
      click_button "Undo"

      expect(page).to have_css(".j-photo-current img")
      expect(find("#entry_remove_image", visible: :all).value).to eq("0")
    end
  end
end
