# frozen_string_literal: true

# Days with more than one entry, from before every way in added to the day's entry (Entry now
# refuses a second). Merges each such day into one entry, so the app, the web and the stats all
# see one entry a day:
#
# - The kept entry is the day's one with a photo (the earliest written, if several), else the
#   earliest written. Its email, prompt and photo stay.
# - Every entry's text, earliest written first, joined with a rule (as adding to a day does).
# - A photo on another entry joins the kept one's in a collage, made before anything is
#   deleted. If that fails, the day is left as it is and reported.
#
#   DuplicateDayMerger.new.report      # => { users: 3, days: 4, extra_entries: 4 }
#   DuplicateDayMerger.new(user_ids: [1]).merge!(apply: false)  # what it would do
class DuplicateDayMerger
  Result = Struct.new(:user_id, :date, :kept_id, :merged_ids, :status, :note, keyword_init: true)

  def initialize(user_ids: nil)
    @user_ids = user_ids.presence
  end

  # [[user_id, Date, count], ...] for every day with more than one entry.
  def days
    scope = Entry.unscoped
    scope = scope.where(user_id: @user_ids) if @user_ids
    scope.group(:user_id, Arel.sql("date::date")).having("COUNT(*) > 1")
         .order(:user_id, Arel.sql("date::date")).count
         .map { |(user_id, date), count| [user_id, date.to_date, count] }
  end

  def report
    found = days
    { users: found.map(&:first).uniq.size, days: found.size, extra_entries: found.sum { |_, _, count| count - 1 } }
  end

  # One Result a day. With apply: false nothing changes (each day's status is "would merge").
  def merge!(apply:)
    days.map { |user_id, date, _count| merge_day(user_id, date, apply: apply) }
  end

  private

  def merge_day(user_id, date, apply:)
    entries = Entry.unscoped.where(user_id: user_id, date: date.all_day).order(:created_at, :id).to_a
    kept = keeper(entries)
    others = entries - [kept]
    photos = others.select { |entry| photo?(entry) }
    result = Result.new(user_id: user_id, date: date, kept_id: kept.id, merged_ids: others.map(&:id))
    return planned(result, photos) unless apply
    return skipped(result) unless collaged?(kept, photos)

    combine(kept, entries, others)
    result.status = "merged"
    result
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { user_id: user_id, date: date.to_s })
    Result.new(user_id: user_id, date: date, status: "failed", note: e.class.name)
  end

  # The image column, not the uploader (which asks storage).
  def photo?(entry)
    entry[:image].present?
  end

  def keeper(entries)
    entries.find { |entry| photo?(entry) } || entries.first
  end

  def planned(result, photos)
    result.status = "would merge"
    result.note = "#{photos.size} more photo(s) into a collage" if photos.any?
    result
  end

  def skipped(result)
    result.status = "skipped"
    result.note = "the photo collage failed; nothing changed"
    result
  end

  # The other entries' photos join the kept entry's in a collage. True when there were none, or
  # the kept entry now has a new image.
  def collaged?(kept, photos)
    return true if photos.empty?

    before = kept[:image]
    ImageCollageJob.new.perform(kept.id, urls: photos.map { |entry| entry.image_url_cdn(cloudflare: false) })
    kept.reload
    photo?(kept) && kept[:image] != before
  end

  def combine(kept, entries, others)
    Entry.transaction do
      kept.body = entries.map { |entry| entry.body.presence }.compact.join("<hr>")
      kept.save!(validate: false) # its date isn't changing; the others go next
      # Their photos are in the kept entry's collage now: delete the rows without the uploader,
      # then the files once the rows are gone.
      Entry.unscoped.where(id: others.map(&:id)).delete_all
    end
    others.each { |entry| entry.remove_image! if photo?(entry) }
  end
end
