# frozen_string_literal: true

# The photo of an entry that was merged into another day's (Entry#finish_merge_into). The entry
# is gone, but its file is still stored under its own day until the photo is saved on the other.
class MovedPhoto
  attr_reader :date

  # date and image are what the entry's columns held.
  def initialize(user:, date:, image:)
    @user = user
    @date = Time.zone.parse(date)
    @image = image
  end

  def url
    stand_in.image_url_cdn(cloudflare: false)
  end

  # Once it's saved on the other entry.
  def delete_file
    stand_in.image.remove!
  rescue StandardError => e
    Sentry.capture_exception(e)
  end

  # Puts the photo back on its own day. False if that day has another photo by now.
  def restore
    entry = @user.existing_entry(date.to_date.to_s) || @user.entries.create!(date: date, body: "<p></p>")
    entry.with_lock do
      next false if entry.image_stored?

      entry.update_columns(image: @image)
    end
  end

  private

  # Never saved: the address of a stored photo is worked out from its entry.
  def stand_in
    @stand_in ||= Entry.new(user_id: @user.id, date: date).tap { |entry| entry[:image] = @image }
  end
end
