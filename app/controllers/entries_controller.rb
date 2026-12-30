# Handle Web Entries
class EntriesController < ApplicationController
  class InvalidDateError < StandardError; end

  include ActionView::Helpers::SanitizeHelper

  layout :page_layout

  before_action :authenticate_user!
  before_action :set_entry, :require_entry_permission, only: [:show, :edit, :update, :destroy, :reflection, :dismiss_image_error]

  before_action :drop_blank_photos, only: [:create, :update]

  rate_limit to: 10, within: 10.minutes, only: :reflection, with: -> { render_reflection({ error: "Too many reflections. Try again in a few minutes." }, status: :too_many_requests) }

  rescue_from InvalidDateError, with: :handle_invalid_date

  # The photo grid's years are sent with their photos until there are this many.
  PHOTOS_AT_ONCE = 60

  def index
    return show_photos if params[:group] == 'photos'

    @entries = current_user.entries

    if params[:subgroup].present? && params[:group].present? && params[:subgroup].to_s.match?(/\A\d+\z/) && params[:group].to_s.match?(/\A\d+\z/)
      begin
        from_date = Date.new(params[:group].to_i, params[:subgroup].to_i, 1)
        to_date = from_date.end_of_month
        @entries = @entries.where(date: from_date..to_date).reorder(date: :asc)
        @title = "Entries from #{from_date.strftime('%b %Y')}"
      rescue ArgumentError
        raise InvalidDateError
      end
    elsif params[:group].present?
      if params[:group].to_s.match?(/\A(19|20)\d{2}\z/)
        start_date = Date.new(params[:group].to_i, 1, 1)
        end_date = Date.new(params[:group].to_i, 12, 31)
        @entries = @entries.where(date: start_date..end_date)
      else
        raise InvalidDateError
      end
      @title = "Entries from #{params[:group]}"
    else
      @title = 'All Entries'
    end

    @entries = @entries.page(params[:page]).per(index_per_page)

    if @entries.empty?
      if flash[:notice].present? # an entry was just deleted, and it was the last one there
        flash.keep(:notice)
        redirect_to url_for(group: params[:group], subgroup: params[:subgroup]) and return if params[:page].to_i > 1
      elsif params[:group].present? || params[:subgroup].present?
        flash[:alert] = "No entries found."
      end
      redirect_to today_path and return
    end

    set_hashtags
    set_sidebar_stats
    @years_by_day = Api::OnThisDay.years_by_day(current_user, @entries)
  end

  def show
    if @entry
      set_hashtags
      set_other_years
      render "show"
    else
      redirect_to entries_path
    end
  end

  # On This Day under each entry of a page of the Journal, all in one go, so that it's there before one
  # is opened (pages/entries/index.js).
  def on_this_day
    @entries = current_user.entries.where(id: params[:ids].to_s.split("-").first(50)).to_a
    @same_days = current_user.is_pro? ? Api::OnThisDay.entries_by_day(current_user, @entries) : Api::OnThisDay.years_by_day(current_user, @entries)
    render layout: false
  end

  # The home page: today's entry (or a prompt to write it), the year so far,
  # and what was written on this day in earlier years.
  def today
    @has_entries = current_user.entries.exists?
    return unless @has_entries

    @writable_days = writable_days
    @rewind_year = rewind_season_year unless rewind_card_done?
    @today_entry = current_user.entries.where(date: @user_today.all_day).first
    @prompt = Inspiration.for_day(@user_today) unless @today_entry
    # Free accounts write only today's entry here.
    @yesterday_unwritten = current_user.is_pro? && current_user.existing_entry((@user_today - 1).to_s).nil?
    set_hashtags
    # A free account: how many entries there are from this day in past years, not the entries
    # (the daily email's "You have 3 entries from this day in past years" links here).
    @years_ago_count = on_this_day_entries.count unless current_user.is_pro?
    @rewind_teaser = rewind_teaser if @years_ago_count&.zero?
    return unless current_user.is_pro?

    set_years_ago
    set_rewind_entry if @years_ago_entries.empty?
  end

  # With nothing written on this day in an earlier year, one from the past, the same as in the
  # iPhone app. It's kept for the day, as finding it can mean reading every entry (for the words
  # the writer leaves out).
  def set_rewind_entry
    key = ["throwback", current_user.id, current_user.updated_at.to_i, @user_today.to_date.iso8601]
    id = Rails.cache.read(key)
    @rewind_entry = current_user.entries.find_by(id: id) if id
    return if @rewind_entry

    @rewind_entry = Api::Throwback.new(current_user, today: @user_today.to_date).entry
    Rails.cache.write(key, @rewind_entry.id, expires_in: 1.day) if @rewind_entry
  end

  # A Free account with nothing from this day in an earlier year: what its own journal has for PRO's
  # Rewind to bring back. Nothing until there are a few past entries.
  def rewind_teaser
    past = current_user.entries.where(date: ...@user_today.beginning_of_day)
    count = past.count
    return if count < 5

    today = @user_today.to_date
    ago = { "a month ago" => today.last_month, "a week ago" => today - 7 }.find { |_, day| past.exists?(date: day.all_day) }&.first
    return { title: "You wrote #{ago} today", body: "PRO brings an entry from your past back to you here every day." } if ago

    first = past.minimum(:date)
    { title: "#{helpers.number_with_delimiter(count)} entries to look back on",
      body: "Your first is from #{first.strftime(first.year == today.year ? '%B %-d' : '%B %Y')}. PRO brings one back to you here every day." }
  end

  # Every entry written on this month and day in an earlier year, as
  # [years back, entry] pairs, most recent year first.
  def on_this_day_entries
    current_user.entries.where("extract(month from date) = ? AND extract(day from date) = ?", @user_today.month, @user_today.day)
                .where("date < ?", @user_today.beginning_of_year)
  end

  def set_years_ago
    on_this_day = on_this_day_entries
    @years_ago_entries = on_this_day.map { |entry| [@user_today.year - entry.date.year, entry] }.sort_by { |years_back, entry| [years_back, entry.id] }
  end

  def random
    @entry = current_user.random_entry
    if @entry
      set_hashtags
      set_other_years
      render "show"
    else
      redirect_to entries_path
    end
  end

  def new
    return new_today if current_user.is_free?

    day = parse_iso_date(params[:day]) || morning_entry_date || @user_today
    # A day has one entry, so Write on a day that has one opens it.
    @entry = current_user.existing_entry(day.to_s)
    return render "edit" if @entry

    @entry = Entry.new(date: day)
  end

  # A month of days: one with an entry opens it, an empty one opens Write.
  def calendar
    @month = [(parse_calendar_date(params[:day]) || @user_today).beginning_of_month, Date.new(1900)].max
    @entries_by_day = current_user.entries.where(date: @month.in_time_zone.all_month).index_by { |entry| entry.date.to_date }
    @writable_days = writable_days

    earliest = current_user.entries.minimum(:date)&.to_date
    @first_month = earliest&.beginning_of_month
    first = [[earliest, @user_today].compact.min, Date.new(1900)].max
    last = [current_user.entries.maximum(:date)&.to_date, @user_today].compact.max
    @calendar_years = [@month.year, *first.year..last.year].uniq.sort.reverse
    @previous_month = @month.prev_month if @month > Date.new(1900)
    @last_month = last.beginning_of_month
    @next_month = @month.next_month if @month < @last_month
    set_sidebar_stats
  end

  def spotify
    songs = current_user.entries.only_spotify
    @song_years = count_by_year(songs)
    @song_year = params[:year].to_s[/\A\d{4}\z/]
    @title = [@song_year, "Songs"].compact.join(" ")
    songs = songs.where(date: Date.new(@song_year.to_i).in_time_zone.all_year) if @song_year
    @entries = songs.page(params[:page]).per(index_per_page)
    # Past the last page, or a year without any, as after deleting the only entry there.
    if @entries.empty? && (@song_year || !@entries.first_page?)
      flash.keep
      return redirect_to spotify_path(year: (@song_year if @song_years.key?(@song_year)))
    end

    set_hashtags
    set_sidebar_stats
    @only_spotify_count = @song_years.values.sum # the other count can be an hour old
  end

  def create
    if current_user.is_free?
      # Their Write page saves through TodayEntriesController, so this came from PRO's.
      flash[:alert] = "<a href='#{subscribe_path}' class='alert-link'>Subscribe to PRO</a> to write with photos and formatting, or on other days.".html_safe
      redirect_to new_entry_path and return
    end

    @existing_entry = current_user.existing_entry(params[:entry][:date].to_s)

    # A day has one entry: new words and photos join the day's entry (a photo alone too).
    if @existing_entry.present? && (params[:entry][:entry].present? || params[:entry][:image].present?)
      @existing_entry.body = "#{@existing_entry.body}<hr>#{params[:entry][:entry]}" if params[:entry][:entry].present?
      if params[:entry][:image].present?
        @existing_entry.uploading_image = true
        if @existing_entry.image_url_cdn.present? || params[:entry][:image].count > 1
          image_urls = collage_from_attachments(Array(params[:entry][:image]))
          ImageCollageJob.perform_later(@existing_entry.id, urls: image_urls)
        elsif params[:entry][:image].present?
          best_attachment = params[:entry][:image].first
          if acceptable_browser_image?(best_attachment)
            process_single_image(@existing_entry, best_attachment)
          else
            @existing_entry.uploading_image = false
            tell_unreadable_photos(best_attachment)
          end
        end
      end
      if @existing_entry.save
        flash[:notice] = "Merged with #{@existing_entry.date.strftime("%B %-d")}"
        flash[:entry_saved] = true
        redirect_to day_entry_path(year: @existing_entry.date.year, month: @existing_entry.date.month, day: @existing_entry.date.day)
      else
        render 'new'
      end
    else
      @entry = current_user.entries.create(entry_params)
      if params[:entry][:image].present? && params[:entry][:image].count > 1
        @entry.uploading_image = true
        image_urls = collage_from_attachments(params[:entry][:image])
        ImageCollageJob.perform_later(@entry.id, urls: image_urls)
      elsif params[:entry][:image].present?
        @entry.uploading_image = true
        best_attachment = params[:entry][:image].first
        if acceptable_browser_image?(best_attachment)
          process_single_image(@entry, best_attachment)
        else
          @entry.uploading_image = false
          tell_unreadable_photos(best_attachment)
        end
      end

      if @entry.save
        flash[:notice] = "Entry saved"
        flash[:entry_saved] = true
        redirect_to day_entry_path(year: @entry.date.year, month: @entry.date.month, day: @entry.date.day)
      else
        render 'new'
      end
    end
  end

  def edit
    store_location
    if current_user.is_free?
      @entry.body = @entry.sanitized_body
    end
  end

  def update
    if current_user.is_free?
      params[:entry][:entry] = @entry.body
      params[:entry].delete(:image)
      params[:entry].delete(:remove_image)
    end
    unless kept_words_since_opened?
      show_both_versions
      return render "edit", status: :unprocessable_content
    end

    @existing_entry = current_user.existing_entry(params[:entry][:date].to_s)

    if @entry.present? && @existing_entry.present? && @entry != @existing_entry && (params[:entry][:entry].present? || keeps_a_photo?)
      # A photo on its way to this entry would have nowhere to land.
      if @entry.uploading_image?
        @entry.body = params[:entry][:entry]
        @entry.errors.add(:base, "This entry's photo is still being saved. Try moving it again in a minute.")
        return render 'edit', status: :unprocessable_content
      end

      # existing entry exists, so add to it
      @existing_entry.body = "#{@existing_entry.body}<hr>#{params[:entry][:entry]}" if params[:entry][:entry].present?
      # This entry's own photo goes along, unless it's being removed.
      moves_photo = @entry.image_stored? && !ActiveModel::Type::Boolean.new.cast(params[:entry][:remove_image])
      collage_urls = []
      @existing_entry.uploading_image = true if moves_photo
      if params[:entry][:image].present?
        @existing_entry.uploading_image = true
        if moves_photo || @existing_entry.image_url_cdn.present? || params[:entry][:image].count > 1
          collage_urls = collage_from_attachments(Array(params[:entry][:image]))
          @existing_entry.uploading_image = moves_photo || collage_urls.any?
        else
          best_attachment = params[:entry][:image].first
          if acceptable_browser_image?(best_attachment)
            process_single_image(@existing_entry, best_attachment)
          else
            @existing_entry.uploading_image = false
            tell_unreadable_photos(best_attachment)
          end
        end
      end
      if @existing_entry.save
        @entry.finish_merge_into(@existing_entry, new_photo_urls: collage_urls, keep_photo: moves_photo)
        flash[:notice] = "Merged with #{@existing_entry.date.strftime('%B %-d')}"
        flash[:entry_saved] = true
        redirect_to day_entry_path(year: @existing_entry.date.year, month: @existing_entry.date.month, day: @existing_entry.date.day) and return
      else
        render 'edit'
      end
    elsif params[:entry][:entry].blank? && !keeps_a_photo?
      @entry.destroy
      flash[:notice] = "Entry deleted"
      redirect_to url_from(session.delete(:return_to)) || entries_path
    else
      # Do not re-download / re-assign the existing image on every edit. That
      # old remote_image_url workaround wiped photos when the CDN fetch failed.
      # Date changes relocate the stored object via Entry#relocate_image_on_date_change instead.
      update_params = entry_params.permit(:entry, :date, :remove_image)
      if @entry.update(update_params)
        # New photos join the one that's there, unless it was just removed.
        if params[:entry][:image].present? && (params[:entry][:image].size > 1 || @entry.image_stored?)
          @entry.update(uploading_image: true)
          image_urls = collage_from_attachments(params[:entry][:image])
          ImageCollageJob.perform_later(@entry.id, urls: image_urls)
        elsif params[:entry][:image].present?
          @entry.update(uploading_image: true)
          best_attachment = params[:entry][:image].first
          if acceptable_browser_image?(best_attachment)
            process_single_image(@entry, best_attachment)
          else
            @entry.update(uploading_image: false)
            tell_unreadable_photos(best_attachment)
          end
        end
        flash[:notice] = "Entry saved"
        flash[:entry_saved] = true
        redirect_to day_entry_path(year: @entry.date.year, month: @entry.date.month, day: @entry.date.day)
      else
        render 'edit'
      end
    end
  end

  # Free accounts can delete their entries too (editing is PRO).
  def destroy
    @entry.destroy
    flash[:notice] = "Entry deleted"
    # Back to the page of the Journal it was deleted from (entries/_entry_menu).
    redirect_to url_from(params[:return_to]) || entries_path
  end

  def review
    return show_all_years if params[:year] == "all"

    remember_rewind_card_opened if params[:from] == "today"
    raw_year = params[:year].presence || (@user_today.month > 11 ? @user_today.year : @user_today.year - 1)
    raise InvalidDateError unless raw_year.to_s =~ /\A(19|20)\d{2}\z/

    @year = raw_year.to_i
    year_range = Date.new(@year, 1, 1)..Date.new(@year, 12, 31)
    @entries = current_user.entries.where(date: year_range).order(date: :asc)
    @total_count = @entries.count
    @years_with_entries = current_user.entries.pluck(:date).compact.map(&:year).uniq.sort
    set_sidebar_stats
    @entry_dates = @entries.pluck(:date).compact.map(&:to_date)
    entry_days = @entry_dates.uniq.sort
    @days_written = entry_days.size
    @longest_streak = entry_days.slice_when { |day, next_day| next_day != day + 1 }.map(&:size).max.to_i
    if @total_count.positive?
      count_words unless current_user.is_free?
      if @total_count > 20
        all_user_entry_count = Entry.where(date: year_range).group(:user_id).reorder("count_all").count.values
        @pctile = (((all_user_entry_count.find_index(@total_count) + 1).to_f / all_user_entry_count.count) * 100).round
      end
    elsif current_user.entries.any?
      prev_year = current_user.entries.first.date.year.to_s
      flash[:alert] = "No entries in #{@year} - sending you back to #{prev_year}"
      redirect_to rewind_path(prev_year)
    else
      flash[:alert] = "No entries to review :("
      redirect_to entries_path
    end
  end

  # A one-off AI reflection on this entry, shown in a modal. Not saved.
  def reflection
    return render_reflection({ error: "AI reflections aren't available on your account." }, status: :forbidden) unless current_user.can_ai?
    return render_reflection({ error: "AI reflections are turned off right now." }, status: :service_unavailable) unless Entry::AiAssistant.configured?
    return render_reflection({ error: "This entry has no text to reflect on." }, status: :unprocessable_content) if @entry.text_body.blank?

    # Before Claude is asked, so the yes is kept even when Claude doesn't answer.
    current_user.agree_to_reflections! if params[:agreed] == "true"
    return render_reflection({ error: "Reload this page, then agree to Reflections to get one." }, status: :forbidden) unless current_user.agreed_to_reflections?
    if AiUsage.monthly_limit_reached?(current_user)
      next_month = Time.current.in_time_zone(current_user.send_timezone).next_month.beginning_of_month
      return render_reflection({ error: "You've used all your reflections for this month. You can ask for more on #{next_month.strftime('%B %-d')}." }, status: :too_many_requests)
    end

    html = @entry.ai_reflection
    if html.present?
      render_reflection({ html: helpers.sanitize(html, tags: %w[p strong em b i ul ol li br]) })
    else
      render_reflection({ error: "The AI couldn't come up with anything for this one. Try again." }, status: :bad_gateway)
    end
  rescue RubyLLM::Error, Faraday::Error => e
    Sentry.capture_exception(e, level: :info)
    render_reflection({ error: "The AI service didn't respond. Try again in a minute." }, status: :bad_gateway)
  end

  # Clear the image_error banner that ImageCollageJob / ProcessEntryImageJob
  # writes to `entries.image_error` when async image processing fails. Called
  # via the × on the alert in `_photo_error.html.erb`.
  def dismiss_image_error
    @entry.update(image_error: nil)
    redirect_back fallback_location: day_entry_path(year: @entry.date.year, month: @entry.date.month, day: @entry.date.day)
  end

  private

  # The reflection, or why there isn't one, and with either a crisis line when the entry suggests
  # one: someone in danger needs it most when the reflection itself didn't come.
  def render_reflection(answer, status: :ok)
    if @entry.suggests_crisis_support?
      answer[:support] = helpers.crisis_support_card(CrisisSupport.helpline_for(params[:time_zone], current_user.send_timezone))
    end
    render json: answer, status: status
  end

  # The lists an entry can be opened from, by controller and action, and what the arrow back
  # to each is called.
  LISTS = {
    "entries#index" => "Journal", "entries#today" => "Today", "entries#spotify" => "Songs", "entries#review" => "Stats",
    "entries#calendar" => "Calendar", "searches#show" => "Search"
  }.freeze

  # Where the arrow on an entry's page goes, as [name, path]: the list it was opened from, or else
  # its month in the Journal.
  def back_from_entry
    from = opened_from
    list = Rails.application.routes.recognize_path(from.path) if from
    name = LISTS["#{list[:controller]}##{list[:action]}"] if list
    name ? [name, from.request_uri] : ["Journal", group_entries_path(@entry.date.year, @entry.date.strftime("%m"))]
  rescue ActionController::RoutingError
    ["Journal", group_entries_path(@entry.date.year, @entry.date.strftime("%m"))]
  end
  helper_method :back_from_entry

  # The address of the page before this one, if it could be a list. (Looking up an address under
  # /admin would ask for an admin.)
  def opened_from
    referrer = URI(url_from(request.referer).to_s)
    referrer if referrer.is_a?(URI::HTTP) && referrer.path.match?(%r{\A/(?:entries|today|search|rewind)(?:/|\z)})
  rescue URI::InvalidURIError
    nil
  end

  # Write and Edit fill the window, all but a Free account's Write (new_today).
  def page_layout
    editor = action_name.in?(%w[edit update]) || (action_name.in?(%w[new create]) && current_user.is_pro?)
    editor ? "editor" : "application"
  end

  # Whether an entry being edited will still have a photo, so it can be saved without words.
  def keeps_a_photo?
    return true if params[:entry][:image].present?

    (@entry.image_stored? || @entry.uploading_image?) && !ActiveModel::Type::Boolean.new.cast(params[:entry][:remove_image])
  end

  # Write on a day that has an entry sends all of it. If it gained words since it was opened, from an
  # emailed reply or the phone, those stay, with what was added here at the end. The browser sends
  # entry[added] only when it can tell that addition from the words that were already there. Falling
  # back to the whole editor would save those words twice.
  def kept_words_since_opened?
    return true if params[:opened_version].blank? || params[:opened_version] == helpers.entry_version(@entry)
    return false unless params[:entry].key?(:added)

    added = params[:entry][:added]
    params[:entry][:entry] = [@entry.body, added].compact_blank.join("<hr>")
    true
  end

  # The entry as it is now, then all of what was written, for the writer to sort out. Their next save
  # is of what they see here, so nothing goes without them taking it out.
  def show_both_versions
    @keep_writing = true
    photos_changed = params[:entry][:image].present? || ActiveModel::Type::Boolean.new.cast(params[:entry][:remove_image])
    @entry.body = [@entry.body, params[:entry][:entry]].compact_blank.join("<hr>")
    flash.now[:alert] = [
      "This entry changed while you were writing, so your changes aren't saved yet. The entry as it is now comes first, then what you wrote, below the line. Remove anything that's there twice, then save.",
      ("Your photo changes weren't kept, so make them again." if photos_changed)
    ].compact.join(" ")
  end

  # Where Cancel on Write and Edit goes: the page they were opened from.
  def leave_editor_path
    from = opened_from
    return from.request_uri if from && !from.path.match?(%r{/(?:new|edit)\z})

    @entry&.persisted? ? day_entry_path(year: @entry.date.year, month: @entry.date.month, day: @entry.date.day) : today_path
  end
  helper_method :leave_editor_path

  # On This Day under an entry: the same day in the journal's other years. A Free account sees
  # how many there are.
  def set_other_years
    other_years = Api::OnThisDay.other_years(@entry)
    @other_years = other_years.to_a if current_user.is_pro?
    @other_years_count = other_years.count unless current_user.is_pro?
  end

  # Write on a Free account: today's entry, as plain text.
  def new_today
    @today_written = current_user.existing_entry(@user_today.to_s).present?
    render "new_today"
  end

  # Up to 10 AM (the journal's time zone), a new entry is likely about the day before: it's
  # dated yesterday when yesterday has no entry yet. A day asked for by name (?day=) is used
  # as is, and nil leaves the form on today. The iOS app's "New Entry" does the same.
  MORNING_ENDS = 10.hours

  def morning_entry_date
    return if params[:day].present?

    now = Time.current.in_time_zone(current_user.send_timezone.presence || "UTC")
    return if now.seconds_since_midnight > MORNING_ENDS

    yesterday = now.to_date - 1
    yesterday unless current_user.existing_entry(yesterday.to_s)
  end

  def entry_params
    # NOTE: `:image` is intentionally NOT permitted here. Entry#image is a
    # singular CarrierWave mount, but the form posts `entry[image][]` as an
    # array (the `multiple: true` file field supports collages of up to N
    # photos). Permitting `image: []` would cause mass-assignment to call
    # `entry.image = <array>`, which CarrierWave then tries to cache and
    # blows up in `workfile_path` with "no implicit conversion of nil into
    # String" on the array entries that have no `original_filename`.
    # The create/update actions read `params[:entry][:image]` directly and
    # route the files to `collage_from_attachments` or `process_single_image`.
    # The resulting "Unpermitted parameter: :image" log line is expected.
    # remote_image_url is not permitted. CarrierWave would download whatever
    # URL the browser sent. Images are uploaded files, or keys this app minted.
    params.require(:entry).permit(:date, :entry, :remove_image)
  end

  def set_entry
    if params[:day].present?
      year, month, day = [params[:year], params[:month], params[:day]].map(&:to_s)
      raise ArgumentError unless [year, month, day].all? { |part| part.match?(/\A\d{1,4}\z/) }

      date = Date.new(year.to_i, month.to_i, day.to_i)
      # entries.date is datetime; match the whole calendar day (see User#existing_entry)
      @entry = current_user.entries.where(date: date.all_day).first
    else
      @entry = current_user.entries.where(id: params[:id]).first
    end
  rescue ArgumentError, TypeError
    @entry = nil
    flash[:alert] = 'Entry not found.'
  end

  def require_entry_permission
    return if @entry.present? && current_user == @entry.user

    flash[:alert] = @entry.blank? ? 'Entry not found.' : 'Not authorized'
    redirect_to entries_path
  end

  def index_per_page
    raw = params[:per]
    per = if raw.is_a?(String) || raw.is_a?(Numeric)
      raw.to_s.match?(/\A\d+\z/) ? raw.to_i : nil
    end
    return Kaminari.config.default_per_page if per.nil? || per <= 0

    per.clamp(1, 50)
  end

  BROWSER_IMAGE_EXTENSIONS = %w[.heic .heif .jpg .jpeg .gif .png .webp].freeze

  # octet-stream is not an allowed stored type. A browser file with that
  # label is kept only when the bytes themselves are an allowed image.
  def acceptable_browser_image?(upload)
    return false if upload.blank?

    filename = upload.original_filename.to_s.downcase
    return false unless BROWSER_IMAGE_EXTENSIONS.any? { |ext| filename.end_with?(ext) }

    declared = upload.content_type.to_s.downcase.split(";").first.to_s.strip
    return true if Entry::ALLOWED_IMAGE_TYPES.include?(declared)
    return false unless declared.blank? || declared == "application/octet-stream"

    sniffed = Marcel::MimeType.for(upload)
    upload.rewind if upload.respond_to?(:rewind)
    Entry::ALLOWED_IMAGE_TYPES.include?(sniffed.to_s.downcase)
  rescue StandardError
    false
  end

  # The form sends a blank along with the files, or alone when none were picked.
  def drop_blank_photos
    photos = params.dig(:entry, :image)
    params[:entry][:image] = photos.compact_blank if photos.is_a?(Array)
  end

  def tell_unreadable_photos(uploads)
    count = [uploads].flatten.size
    flash[:alert] = ImageCollageJob.skipped_message(count) if count.positive?
  end

  def collage_from_attachments(attachments, existing_image_url: nil)
    attachments, unreadable = attachments.partition do |att|
      Entry::ALLOWED_IMAGE_TYPES.include?(Marcel::MimeType.for(att))
    end
    tell_unreadable_photos(unreadable)

    add_dev = "/development" unless Rails.env.production?
    folder = "uploads#{add_dev}/tmp/#{Date.today.strftime("%Y-%m-%d")}/"

    attachments.first(CollageGenerator::MAX_IMAGES).map do |att|
      # Convert HEIC to JPEG if needed
      filename = att.original_filename
      if File.extname(att.original_filename)&.downcase == ".heic" || File.extname(att.original_filename)&.downcase == ".heif" || att.content_type&.include?("heic") || att.content_type&.include?("heif")
        begin
          tempfile = ImageConverter.new(tempfile: att).call
          jpeg_file = ActionDispatch::Http::UploadedFile.new(
            {
              filename: "#{filename.split('.').first}.jpg",
              tempfile: tempfile,
              type: 'image/jpg',
              head: "Content-Disposition: form-data; name=\"property[images][]\"; filename=\"#{filename.split('.').first}.jpg\"\r\nContent-Type: image/jpg\r\n"
            }
          )
          att = jpeg_file
        rescue => e
          Rails.logger.error "Failed to convert HEIC to JPEG: #{e.message}"
        end
      end

      file_key = "#{folder}#{SecureRandom.uuid}#{File.extname(filename)}"
      file = UploadToS3.new(file_key: file_key, body: att).call
      file.public_url
    end
  end

  def search_params
    params.require(:search).permit(:term).merge(user: current_user)
  end

  def set_hashtags
    @hashtags = current_user.original_hashtags.to_a.index_by { |h| h.tag&.downcase }
  end

  # Stats for the whole journal: the iPhone app's totals, and what the years look like side by side.
  def show_all_years
    stats = Api::JournalStats.new(current_user, today: @user_today.to_date)
    @entry_dates = stats.entry_dates
    if @entry_dates.empty?
      flash[:alert] = "No entries to review :("
      return redirect_to entries_path
    end

    set_sidebar_stats
    @total_count = @entry_dates.size
    @days_written = stats.dates.size
    @longest_streak = stats.longest_streak
    @longest_streak_year = stats.longest_streak_year
    @years_with_entries = @entry_dates.map(&:year).uniq
    # A year with nothing written still gets its row, unless a very old entry would add dozens of them.
    years = @years_with_entries.first..@years_with_entries.last
    @grid_years = years.count <= 30 ? years.to_a : @years_with_entries
    unless current_user.is_free?
      @word_count = stats.total_words
      @top_words = Entry::TopWords.new(current_user.entries).first(25)
      @top_hashtags = Api::HashtagCounts.new(current_user, since: @entry_dates.first, upto: @entry_dates.last).top(25).map { |row| ["##{row[:tag]}", row[:count]] }
    end
    render "all_years"
  end

  # What Stats says about a year's words (review).
  def count_words
    @word_count = @entries.unscope(:order).sum(:word_count) # as Api::JournalStats does, so the years add up to All years
    @top_words = Entry::TopWords.new(@entries).first(25)
    @top_hashtags = most_used(current_user.used_hashtags(@entries, false).map { |tag| "##{tag}" })
  end

  # The 25 there are most of, with how many.
  def most_used(words)
    words.tally.sort_by { |word, count| [-count, word] }.first(25)
  end

  # The empty days that open Write: any from 1900 to today, or only today on a Free account. (Write itself
  # takes tomorrow too, for someone who's ahead of the time zone in their settings.)
  def writable_days
    current_user.is_pro? ? Date.new(1900)..@user_today : @user_today..@user_today
  end

  # The year Today invites a look back on, from December 10 to January 10, once it has a few entries:
  # the same as in the iOS app (RewindSeason).
  def rewind_season_year
    year = if @user_today.month == 12 && @user_today.day >= 10
      @user_today.year
    elsif @user_today.month == 1 && @user_today.day <= 10
      @user_today.year - 1
    end
    year if year && current_user.entries.where(date: Date.new(year).all_year).count >= 5
  end

  # That invitation goes away five days after it's first opened, on that browser: a cookie named for
  # the account, as in PasskeyOffer, has when that was, and lasts longer than the invitation is up. It's
  # set here and not in the page because Safari drops a page's own cookies after a week.
  def rewind_card_done?
    opened = cookies[rewind_card_cookie]
    opened.present? && Time.zone.at(opened.to_i) <= 5.days.ago
  end

  def remember_rewind_card_opened
    return if cookies[rewind_card_cookie].present?

    cookies[rewind_card_cookie] = {
      value: Time.current.to_i.to_s, expires: 40.days, httponly: true, same_site: :lax, secure: request.ssl?
    }
  end

  def rewind_card_cookie
    "rewind_opened_#{current_user.id}"
  end

  # Every photo, under its year. A long journal has too many to send at once, so the page has only the
  # newest years' photos, or those of the year in the address and the ones before it. The other years
  # hold their place, and are asked for here as they're scrolled to (photo_years.js).
  def show_photos
    photos = current_user.entries.only_images
    @title = 'Photos'
    @photo_years = count_by_year(photos).transform_keys(&:to_i)
    @photos_by_year = photos_in(photos, years_sent(@photo_years, from: params[:subgroup].to_s.to_i))

    set_hashtags
    set_sidebar_stats
    @only_images_count = @photo_years.values.sum # the other count can be an hour old
    render "photos"
  end

  # That year and those before it, until there are PHOTOS_AT_ONCE. The newest, if it has no photos.
  def years_sent(counts, from:)
    total = 0
    counts.drop(counts.keys.index(from) || 0).take_while { |_year, count| (total += count) - count < PHOTOS_AT_ONCE }.map(&:first)
  end

  # Only what the grid shows, without the words (or decrypting them). Entry#uploading_image? needs
  # uploading_image_at.
  def photos_in(photos, years)
    return {} if years.empty?

    photos.select(:id, :user_id, :date, :image, :uploading_image_at)
          .where(date: Date.new(years.last)...Date.new(years.first + 1))
          .group_by { |entry| entry.date.year }
  end

  # How many of these entries each year has, the latest first: { "2026" => 70 }.
  def count_by_year(entries)
    entries.unscope(:order).group("DATE_PART('year', date)").count.transform_keys { |k| k.to_i.to_s }.sort.reverse.to_h
  end

  # The year a page under Journal is showing, if it's one: of entries, songs, stats or the calendar.
  def year_showing
    @month&.year&.to_s || @year&.to_s || @song_year || params[:group].to_s[/\A(19|20)\d{2}\z/]
  end
  helper_method :year_showing

  def set_sidebar_stats
    @all_entries = current_user.entries
    all_entries_size = @all_entries.count

    # Consolidate main counts into a single query for speed
    stats = Rails.cache.fetch("user_#{current_user.id}_main_stats_#{all_entries_size}", expires_in: 1.hour) do
      @all_entries.unscope(:order).select(
        "count(*) as total",
        "count(*) FILTER (WHERE image IS NOT NULL AND image != '') as images",
        "count(*) FILTER (WHERE songs::text NOT IN ('[]', '{}')) as spotify"
      ).take.attributes.slice("total", "images", "spotify")
    end

    @total_entries_count = stats["total"].to_i
    @only_images_count = stats["images"].to_i
    @only_spotify_count = stats["spotify"].to_i

    @entries_by_year = Rails.cache.fetch("user_#{current_user.id}_entries_by_year_#{all_entries_size}", expires_in: 1.hour) do
      count_by_year(@all_entries)
    end
    return unless action_name.in?(%w[index calendar])

    # The months of the year that's open, or else of the latest.
    @open_year = year_showing || @entries_by_year.keys.first
    @entries_by_month = Rails.cache.fetch("user_#{current_user.id}_entries_by_month_#{@open_year}_#{all_entries_size}", expires_in: 1.hour) do
      @all_entries.unscope(:order).where("DATE_PART('year', date) = ?", @open_year).group("DATE_PART('month', date)").count.transform_keys { |k| k.to_i }.to_h
    end
  end

  def handle_invalid_date
    flash[:alert] = "Invalid date format"
    redirect_to entries_path
  end

  # Parse a user-supplied ISO date (YYYY-MM-DD) for use in SQL bind params.
  # Returns nil for blank/invalid input so callers can fall back to a default.
  def parse_iso_date(value)
    return nil if value.blank?

    Date.iso8601(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  # Calendar deep links use YYYY-MM or YYYY-MM-DD (from the entries sidebar).
  def parse_calendar_date(value)
    return if value.blank?

    str = value.to_s
    if str.match?(/\A\d{4}-\d{2}-\d{2}\z/)
      Date.iso8601(str)
    elsif str.match?(/\A\d{4}-\d{2}\z/)
      Date.strptime(str, '%Y-%m')
    end
  rescue Date::Error, ArgumentError, TypeError
    nil
  end

  def sanitize_search_term(term)
    sanitize(term, tags: [])
  end

  def process_single_image(entry, attachment)
    file_key = "uploads/tmp/#{entry.user.id}/#{Date.today.strftime("%Y-%m-%d")}/#{SecureRandom.uuid}#{File.extname(attachment.original_filename)}"
    file = UploadToS3.new(file_key: file_key, body: attachment.read).call

    ProcessEntryImageJob.perform_later(
      entry.id,
      file.key
    )
  end
end
