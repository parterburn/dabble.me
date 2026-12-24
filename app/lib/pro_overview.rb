# frozen_string_literal: true

# What a PRO account's page at /subscribe shows of the person's own journal: how much is in it,
# its latest photos, and what's there from this day in past years. Dates, counts and photos
# only; no entry text is read (or decrypted).
class ProOverview
  RECENT_PHOTOS = 6

  delegate :entries, :photos, :words, :since, to: :totals

  def initialize(user, today:)
    @user = user
    @today = today
  end

  def any_entries?
    entries.positive?
  end

  # The newest photos, for thumbnails. Skips ones still being processed.
  def recent_photos
    @recent_photos ||= @user.entries.only_images.where(uploading_image_at: nil)
                            .select(:id, :user_id, :date, :image, :uploading_image_at).limit(RECENT_PHOTOS).to_a
  end

  def on_this_day_count
    @on_this_day_count ||= @user.entries.where("extract(month from date) = ? AND extract(day from date) = ?", @today.month, @today.day)
                                .where(date: ...@today.beginning_of_year).count
  end

  # The latest year with something to look back on.
  def rewind_year
    @rewind_year ||= @user.entries.where(date: ..@today.end_of_day).maximum(:date)&.year
  end

  private

  Totals = Data.define(:entries, :photos, :words, :since)
  private_constant :Totals

  def totals
    @totals ||= Totals.new(*@user.entries.unscope(:order).pick(
      Arel.sql("COUNT(*)"),
      Arel.sql("COUNT(*) FILTER (WHERE image IS NOT NULL AND image != '')"),
      Arel.sql("COALESCE(SUM(word_count), 0)"),
      Arel.sql("MIN(date)")
    ))
  end
end
