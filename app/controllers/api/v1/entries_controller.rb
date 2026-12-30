# frozen_string_literal: true

module Api
  module V1
    class EntriesController < BaseController
      # How far back the app keeps entries for reading offline.
      RECENT_DAYS = 31

      # Free accounts can write text entries (like free email replies); photos, editing,
      # deleting and On This Day are PRO.
      # Free accounts can write and delete; editing, photos and links are PRO.
      before_action :require_pro!, only: %i[update on_this_day memory_days]
      before_action :require_pro_for_photos!, only: :create
      # Before the entry is looked for: one saved and since deleted has no entry to find.
      before_action :answer_repeated_save, only: %i[create update]
      before_action :set_entry, only: %i[show same_day update destroy]

      # GET /api/v1/entries?page=&per=&year=&month=&photos=1&songs=1 (photos: only entries with
      # a photo; songs: only entries with a Spotify song, for the app's Playlist)
      def index
        entries = current_user.entries
        entries = entries.where("image IS NOT NULL AND image != ''") if params[:photos] == '1'
        entries = entries.where("songs::text NOT IN ('[]', '{}')") if params[:songs] == '1'
        if params[:year].present?
          year = params[:year].to_s
          month = params[:month].to_s
          return render_error(:unprocessable_content, 'invalid_date', 'Invalid year.') unless year.match?(/\A(19|20)\d{2}\z/)

          if month.present?
            return render_error(:unprocessable_content, 'invalid_date', 'Invalid month.') unless month.match?(/\A(1[0-2]|0?[1-9])\z/)

            from = Date.new(year.to_i, month.to_i, 1)
            entries = entries.where(date: from.beginning_of_day..from.end_of_month.end_of_day)
          else
            entries = entries.where(date: Date.new(year.to_i, 1, 1).beginning_of_day..Date.new(year.to_i, 12, 31).end_of_day)
          end
        end

        render json: paginated(entries)
      end

      def show
        render json: { entry: EntrySerializer.full(@entry) }
      end

      # GET /api/v1/entries/:id/same_day: the entry's calendar day in other years, for On This Day
      # under an entry in the app. PRO gets the entries; a free account only how many there are.
      def same_day
        render json: same_day_json(OnThisDay.other_years(@entry))
      end

      # GET /api/v1/entries/day?date=YYYY-MM-DD: one calendar day, for the app's prev/next arrows
      # on an open entry, which step a day at a time. The day's entry (or null), the nearest
      # entries before and after it (only on a day without one: an entry carries its own), and
      # its date in other years (On This Day, as same_day).
      def day
        date = journal_date(params[:date])
        return render_error(:unprocessable_content, 'invalid_date', 'Date must be YYYY-MM-DD.') unless date

        entry = current_user.existing_entry(date)
        unless entry
          entries = current_user.entries.unscope(:order)
          previous = entries.where(date: ...date.beginning_of_day).order(date: :desc).first
          following = entries.where('date > ?', date.end_of_day).order(date: :asc).first
        end
        render json: {
          date: date.iso8601,
          entry: entry && EntrySerializer.full(entry),
          previous_entry: previous && { id: previous.id, date: previous.date.to_date.iso8601 },
          next_entry: following && { id: following.id, date: following.date.to_date.iso8601 },
          same_day: same_day_json(OnThisDay.other_years_on(current_user, date))
        }
      end

      # GET /api/v1/entries/recent: the last month's entries in full (RECENT_DAYS, newest first), for
      # the app to keep on the phone and show when it's offline.
      def recent
        since = OnThisDay.today_for(current_user) - RECENT_DAYS
        entries = current_user.entries.where(date: since.beginning_of_day..).to_a
        before = current_user.entries.where(date: ...since.beginning_of_day).first
        render json: { since: since.iso8601, entries: EntrySerializer.full_list(entries, around: [before]) }
      end

      # GET /api/v1/entries/months: every month with entries, newest first, for the
      # Journal tab's month sections and year/month scrubber. `photos=1` counts only entries
      # with a photo (the headings of Journal > Photos).
      def months
        entries = current_user.entries
        entries = entries.only_images if params[:photos] == "1"
        counts = entries.unscope(:order)
                        .group(Arel.sql("DATE_PART('year', date)"), Arel.sql("DATE_PART('month', date)"))
                        .count
        months = counts.map { |(year, month), count| { year: year.to_i, month: month.to_i, count: count } }
                       .sort_by { |m| [-m[:year], -m[:month]] }
        render json: { months: months }
      end

      # GET /api/v1/entries/days — every date with an entry (YYYY-MM-DD, newest first), for the
      # Journal's jump-to-a-day calendar. Dates only.
      def days
        entries = current_user.entries.unscope(:order)
        # `since=2026-10-25`: only the days from then on (the app's row of the last five days).
        since = Date.iso8601(params[:since].to_s) rescue nil
        entries = entries.where(date: since.beginning_of_day..) if since
        dates = entries.distinct.pluck(Arel.sql("DATE(date)"))
        render json: { days: dates.compact.sort.reverse.map(&:iso8601) }
      end

      # GET /api/v1/entries/memory_days?days=30 — upcoming days (from today, in the journal's
      # time zone) that have entries from earlier years, for the app's On This Day reminders.
      # Counts only, never entry text: notifications can show up on a lock screen.
      def memory_days
        days = params[:days].to_s.match?(/\A\d+\z/) ? params[:days].to_i.clamp(1, 60) : 30
        today = OnThisDay.today_for(current_user)
        month = Arel.sql("DATE_PART('month', date)")
        day = Arel.sql("DATE_PART('day', date)")
        by_month_day = current_user.entries.unscope(:order)
                                   .where('date < ?', today.beginning_of_day)
                                   .group(month, day)
                                   .pluck(month, day, Arel.sql('COUNT(*)'), Arel.sql("MIN(DATE_PART('year', date))"))
                                   .to_h { |m, d, count, first_year| [[m.to_i, d.to_i], [count, first_year.to_i]] }

        upcoming = (0...days).filter_map do |offset|
          date = today + offset
          count, first_year = by_month_day[[date.month, date.day]]
          { date: date.iso8601, count: count, first_year: first_year } if count
        end
        render json: { days: upcoming }
      end

      def random
        entry = current_user.random_entry
        return render_error(:not_found, 'not_found', 'No entries yet.') unless entry

        render json: { entry: EntrySerializer.full(entry) }
      end

      # Entries from this calendar day in earlier years (PRO on the web too).
      def on_this_day
        render json: { entries: OnThisDay.entries(current_user).map { |entry| EntrySerializer.summary(entry) } }
      end

      # POST /api/v1/entries { date: "YYYY-MM-DD", document: [...] | body: "plain text", uploaded_image_keys: [...] }
      # Appends to that day's entry if one exists, matching the web compose flow.
      #
      # `client_key` (a UUID, here and on update) names this save: sent again with the same one,
      # because the app never got its answer, it adds nothing and answers with the entry
      # (`repeated: true`), or `already_saved` when that entry has since gone.
      def create
        body_html = document_html if params.key?(:document)
        return if performed?

        result = nil
        saved = save_once do
          result = Mcp::EntryCreator.new(user: current_user).create(
            date_string: params[:date].presence || Mcp::Tools::Helpers.default_entry_date_iso8601(current_user),
            body_text: params[:body],
            body_html: body_html,
            merge_with_existing: true,
            uploaded_image_keys: Array(params[:uploaded_image_keys]).map(&:to_s)
          )
          current_user.entries.find(result[:entry][:id]) if result[:success]
        end
        return if performed?
        return render_error(:unprocessable_content, 'invalid', 'Could not save the entry.', details: result[:errors]) unless saved

        render json: { entry: EntrySerializer.full(saved), merged: result[:merged] },
               status: result[:merged] ? :ok : :created
      end

      # PATCH /api/v1/entries/:id { document: [...], date: "2026-11-03", merge: true,
      #                            remove_image: true, uploaded_image_keys: [...] }
      # Any of them. Saving a `document` replaces the entry's HTML with it, so one the serializer
      # marked `document_simplified` loses the formatting that was left out. New photos join the
      # entry's photo in a collage (like adding to a day on create), or replace it with remove_image.
      # `date` moves the entry to another day, and its photo with it. A day that has an entry
      # already answers `date_taken`, unless `merge: true` comes too (see merge_into).
      #
      # `base_version` is the `body_version` the edit started from. If the entry's words have
      # changed since (an email added to it, say), nothing is saved and the answer is `changed`.
      # `client_key` as on create, including a merge: the same key answers with the entry that
      # was kept, even after the one that was moved has gone.
      def update
        if params[:date].present?
          date = Date.iso8601(params[:date].to_s) rescue nil
          return render_error(:unprocessable_content, 'invalid_date', 'Date must be YYYY-MM-DD.') unless date

          if date != @entry.date.to_date
            if date > OnThisDay.today_for(current_user) + 1
              return render_error(:unprocessable_content, 'invalid_date', "An entry can't be dated in the future.")
            end
            other = current_user.entries.where(date: date.all_day).where.not(id: @entry.id).first
            if other && !ActiveModel::Type::Boolean.new.cast(params[:merge])
              # The app asks first, then sends `merge: true`.
              return render_error(:unprocessable_content, 'date_taken', "You already have an entry on #{date.strftime('%B %-d, %Y')}.")
            end
            return merge_into(other) if other

            @entry.date = date.iso8601
          end
        end

        photo_keys = Array(params[:uploaded_image_keys]).map { |key| key.to_s.strip }.compact_blank.uniq
        unless photo_keys.all? { |key| Mcp::PresignedImageUpload.key_allowed_for_user?(current_user, key) }
          return render_error(:unprocessable_content, 'invalid', 'A photo upload is not valid for this account.')
        end

        remove_image = ActiveModel::Type::Boolean.new.cast(params[:remove_image])
        keeps_photo = @entry.image_stored? && !remove_image

        if params.key?(:document)
          html = document_html
          return if performed?
          if Rails::HTML5::FullSanitizer.new.sanitize(html).strip.blank?
            # No words is fine when the entry still has a photo (as on create): stored the way
            # a photo-only entry is created.
            unless keeps_photo || photo_keys.any?
              return render_error(:unprocessable_content, 'invalid', 'Entry cannot be blank. Delete the entry instead.')
            end

            html = '<p></p>'
          end

          @entry.body = html
        end

        @entry.remove_image = true if remove_image && @entry.image_stored?
        if photo_keys.size + (keeps_photo ? 1 : 0) > CollageGenerator::MAX_IMAGES
          return render_error(:unprocessable_content, 'invalid', "An entry can have up to #{CollageGenerator::MAX_IMAGES} photos.")
        end

        collage = photo_keys.size > 1 || (photo_keys.any? && keeps_photo)
        @entry.uploading_image = true if photo_keys.any?
        saved = save_once do
          # (Together, so the entry is held from the look at its words until they're replaced.)
          Entry.transaction do
            render_changed_since_base
            @entry if !performed? && @entry.save
          end
        end
        return if performed?

        if saved
          if collage
            ImageCollageJob.perform_later(@entry.id, urls: photo_keys.map { |key| Mcp::PresignedImageUpload.public_url(key) })
          elsif photo_keys.any?
            ProcessEntryImageJob.perform_later(@entry.id, photo_keys.first)
          end
          render json: { entry: EntrySerializer.full(@entry.reload) }
        else
          render_error(:unprocessable_content, 'invalid', 'Could not save the entry.', details: @entry.errors.full_messages)
        end
      end

      def destroy
        @entry.destroy
        head :no_content
      end

      # Moving an entry onto a day that has one, with `merge: true`: this entry's text (as edited,
      # when a document came too) goes on the end of that day's entry after a rule, as the web
      # merges them, and its photo joins that entry's (a collage when both have one). This
      # entry is then gone; the response is the merged one.
      def merge_into(other)
        # A photo on its way to this entry would have nowhere to land.
        return render_photo_on_its_way if @entry.uploading_image?

        # Its photo (unless it's being removed) and any added in this edit. Checked before anything
        # is saved or deleted: a bad upload or too many photos leaves both entries as they were.
        keys = Array(params[:uploaded_image_keys]).map { |key| key.to_s.strip }.compact_blank.uniq
        unless keys.all? { |key| Mcp::PresignedImageUpload.key_allowed_for_user?(current_user, key) }
          return render_error(:unprocessable_content, 'invalid', 'A photo upload is not valid for this account.')
        end

        photos = keys.map { |key| Mcp::PresignedImageUpload.public_url(key) }
        keeps_photo = false
        collage = nil
        merged = save_once do
          Entry.transaction do
            # Hold both until the source is gone, and read the words again under that lock.
            # A lock taken outside a transaction is released when the SELECT ends.
            [other.id, @entry.id].sort.each { |id| current_user.entries.lock.find(id) }
            render_changed_since_base
            next if performed?

            other = current_user.entries.find(other.id)
            @entry = current_user.entries.find(@entry.id)
            # (One may have started on its way since the look above.)
            if @entry.uploading_image?
              render_photo_on_its_way
              next
            end
            body = @entry.body
            if params.key?(:document)
              body = document_html
              next if performed?
            end
            # (A photo-only entry's empty paragraph adds no rule or blank line to the other's text.)
            texts = [other.body, body].select { |html| Rails::HTML5::FullSanitizer.new.sanitize(html.to_s).strip.present? }
            other.body = texts.join('<hr>').presence || other.body

            keeps_photo = @entry.image_stored? && !ActiveModel::Type::Boolean.new.cast(params[:remove_image])
            if photos.size + [keeps_photo, other.image_stored?].count(true) > CollageGenerator::MAX_IMAGES
              render_error(:unprocessable_content, 'invalid',
                           "Together these entries would have more than #{CollageGenerator::MAX_IMAGES} photos. Remove some, then merge.")
              next
            end

            other.uploading_image = true if photos.any? || keeps_photo
            unless other.save
              render_error(:unprocessable_content, 'invalid', 'Could not merge the entries.', details: other.errors.full_messages)
              next
            end

            collage = { keep_photo: keeps_photo, moved_photo: ({ date: @entry.date.iso8601, image: @entry[:image] } if keeps_photo && @entry.image_stored?) }
            if keeps_photo && @entry.image_stored?
              @entry.delete
            else
              @entry.destroy!
            end
            other
          end
        end
        return if performed?
        return render_error(:unprocessable_content, 'invalid', 'Could not merge the entries.') unless merged

        if collage
          if collage[:moved_photo]
            ImageCollageJob.perform_later(merged.id, urls: photos, moved_photo: collage[:moved_photo])
          elsif photos.any?
            ImageCollageJob.perform_later(merged.id, urls: photos)
          end
        end
        render json: { entry: EntrySerializer.full(merged.reload), merged: true }
      end

      private

      def render_photo_on_its_way
        render_error(:unprocessable_content, 'invalid', "This entry's photo is still being saved. Try again in a minute.")
      end

      def client_key
        params[:client_key].to_s.downcase.presence
      end

      # A save the app has sent before (see create): answered without doing any of it again.
      def answer_repeated_save
        return unless client_key
        return render_error(:unprocessable_content, "invalid", "client_key must be a UUID.") unless client_key.match?(EntrySubmission::KEY_FORMAT)

        submission = EntrySubmission.find_by(user: current_user, client_key: client_key)
        render_repeated_save(submission) if submission
      end

      def render_repeated_save(submission)
        entry = submission.entry
        return render_error(:gone, "already_saved", "This was already saved, and its entry has since been deleted.") unless entry

        render json: { entry: EntrySerializer.full(entry), merged: false, repeated: true }
      end

      # Saves (the block returns the saved entry, or nil) once for this client_key. Without one, an
      # older build, simply saves. Renders the answer itself when there was nothing to do.
      def save_once(&save)
        return save.call unless client_key

        submission, repeated = EntrySubmission.once(current_user, client_key, &save)
        return submission&.entry unless repeated

        render_repeated_save(submission)
        nil
      rescue EntrySubmission::DayTaken
        render_error(:conflict, "try_again", "That day's entry was being saved at the same moment. Please try again.")
        nil
      end

      # Says so, and saves nothing, when the entry's words aren't the ones this edit started from.
      # Looked at again here, holding the entry, so an email can't be added to it in between.
      def render_changed_since_base
        base = params[:base_version].to_s
        return if base.blank? || !params.key?(:document)
        return if base == EntrySerializer.body_version(current_user.entries.lock.find(@entry.id))

        render_error(:conflict, "changed", "This entry changed somewhere else while you were editing it.")
        nil
      end

      # On This Day for a day: PRO gets the entries; a free account only how many there are.
      def same_day_json(others)
        return { available: false, count: others.count, entries: [] } unless current_user.is_pro?

        records = others.to_a
        { available: true, count: records.size, entries: records.map { |other| EntrySerializer.summary(other) } }
      end

      # A YYYY-MM-DD param as a Date, or nil: only four-digit years from 1900 on (Date.iso8601
      # also takes signed and expanded years, which Postgres can't hold).
      def journal_date(value)
        value = value.to_s
        return unless value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

        date = Date.iso8601(value)
        date if date.year >= 1900
      rescue Date::Error
        nil
      end

      def require_pro_for_photos!
        return if current_user.is_pro? || Array(params[:uploaded_image_keys]).compact_blank.empty?

        render_error(:forbidden, 'pro_required', 'Adding photos is part of Dabble Me PRO.')
      end

      def set_entry
        @entry = current_user.entries.find(params[:id])
      end

      def document_html
        EntryDocument.to_html(params[:document], links: current_user.is_pro?)
      rescue EntryDocument::InvalidDocument => e
        render_error(:unprocessable_content, 'invalid_document', e.message)
        nil
      end
    end
  end
end
