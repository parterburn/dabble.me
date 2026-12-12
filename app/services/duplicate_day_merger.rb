# frozen_string_literal: true

# Days with more than one entry, from before every way in added to the day's entry (Entry now
# refuses a second). Merges each such day into one entry, so the app, the web and the stats all
# see one entry a day:
#
# - The kept entry is the day's one with a photo, else the earliest written. Its photo, email
#   and prompt stay.
# - Every entry's text, earliest written first, joined with a rule (as adding to a day does).
#   Entries with no text (a photo alone) add none, and the same words twice are kept once.
# - A day where more than one entry has a photo, or a photo is still being processed, is left
#   as it is and reported, to merge by hand: nothing here deletes a photo. So is a day before
#   1900 (a mistyped year: those entries likely belong on different days).
# - The day's rows are locked and read again before writing, so an edit made meanwhile is kept.
#
#   DuplicateDayMerger.new.report      # => { users: 3, days: 4, extra_entries: 4 }
#   DuplicateDayMerger.new(user_ids: [1]).merge!(apply: false)  # what it would do
class DuplicateDayMerger
  Result = Struct.new(:user_id, :date, :kept_id, :merged_ids, :status, :note, keyword_init: true)

  def initialize(user_ids: nil)
    @user_ids = user_ids.presence
  end

  # [[user_id, Date, count], ...] for every day with more than one entry. One full scan, so it's
  # read once per merger.
  def days
    @days ||= begin
      scope = Entry.unscoped
      scope = scope.where(user_id: @user_ids) if @user_ids
      scope.group(:user_id, Arel.sql("date::date")).having("COUNT(*) > 1")
           .order(:user_id, Arel.sql("date::date")).count
           .map { |(user_id, date), count| [user_id, date.to_date, count] }
    end
  end

  def report
    { users: days.map(&:first).uniq.size, days: days.size, extra_entries: days.sum { |_, _, count| count - 1 } }
  end

  # One Result a day. With apply: false nothing changes (each day's status is "would merge").
  def merge!(apply:)
    days.map { |user_id, date, _count| merge_day(user_id, date, apply: apply) }
  end

  private

  def merge_day(user_id, date, apply:)
    entries = day_entries(user_id, date)
    kept = keeper(entries)
    result = Result.new(user_id: user_id, date: date, kept_id: kept.id, merged_ids: (entries - [kept]).map(&:id))
    reason = hands_off(entries)
    return finish(result, "skipped", reason) if reason
    return finish(result, "would merge", ("same text, kept once" if texts(entries).size < entries.size)) unless apply

    apply_merge(result, user_id, date, entries.map(&:id))
  rescue StandardError => e
    Sentry.capture_exception(e, extra: { user_id: user_id, date: date.to_s })
    Result.new(user_id: user_id, date: date, status: "failed", note: e.class.name)
  end

  # Locks the day's rows and reads them again: a day that changed since is left for another run.
  def apply_merge(result, user_id, date, ids)
    merged = Entry.transaction do
      fresh = day_entries(user_id, date, lock: true)
      next false if fresh.map(&:id).sort != ids.sort

      combine(fresh.find { |entry| entry.id == result.kept_id }, fresh)
      true
    end
    merged ? finish(result, "merged") : finish(result, "skipped", "changed while merging; run again")
  end

  def day_entries(user_id, date, lock: false)
    scope = Entry.unscoped.where(user_id: user_id, date: date.all_day).order(:created_at, :id)
    (lock ? scope.lock : scope).to_a
  end

  # Why a day is left for a person to merge, or nil.
  def hands_off(entries)
    return "the date looks mistyped (year #{entries.first.date.year}); fix the dates by hand" if entries.first.date.year < 1900
    return "#{entries.count { |entry| photo?(entry) }} entries have photos; merge by hand" if entries.count { |entry| photo?(entry) } > 1

    "a photo is still being processed" if entries.any? { |entry| entry.uploading_image_at.present? }
  end

  def finish(result, status, note = nil)
    result.status = status
    result.note = note
    result
  end

  # The image column, not the uploader (which asks storage).
  def photo?(entry)
    entry[:image].present?
  end

  def keeper(entries)
    entries.find { |entry| photo?(entry) } || entries.first
  end

  # The day's texts, earliest first: none that are empty, and the same words once (an import
  # run twice left many days with the same entry twice).
  def texts(entries)
    entries.map(&:body)
           .reject { |body| plain(body).empty? }
           .uniq { |body| plain(body) }
  end

  def plain(body)
    Rails::HTML5::FullSanitizer.new.sanitize(body.to_s).squish
  end

  def combine(kept, entries)
    texts = texts(entries)
    kept.body = texts.join("<hr>") if texts.any?
    kept.save!(validate: false) # its date isn't changing; the others go next
    # No other entry has a photo (see hands_off), so there are no files to remove.
    Entry.unscoped.where(id: (entries - [kept]).map(&:id)).delete_all
  end
end
