# frozen_string_literal: true

# What the importers of another app's export share: the tally of what happened,
# and saving one day's writing with its photos. A subclass names its SOURCE,
# reads the uploaded file in #import!, and calls #save_day.
class JournalImporter
  Result = Struct.new(:imported, :skipped, :errors, keyword_init: true)

  def initialize(user:, path:)
    @user = user
    @path = path
    @imported = 0
    @skipped = []
    @errors = []
  end

  private

  def result
    Result.new(imported: @imported, skipped: @skipped, errors: @errors)
  end

  # Saves the day's entry. A photo that can't be used (unreadable, too big)
  # doesn't cost the person their writing: the text is saved without it.
  def save_day(date, body, photo_paths)
    problem = try_save(date, body, photo_paths)
    return @imported += 1 if problem.nil?

    if photo_paths.present? && body.present? && try_save(date, body, []).nil?
      @imported += 1
      problem = "imported without its photo (#{problem})"
    end
    @errors << "#{date}: #{problem}"
  end

  # Returns what went wrong, or nil.
  def try_save(date, body, photo_paths)
    entry = @user.entries.new(date: date, body: body.presence || "<p></p>", inspiration: source_inspiration)
    attach_photos!(entry, photo_paths)
    return if entry.save

    entry.errors.full_messages.to_sentence
  rescue StandardError => e
    # The message goes in an email to the person, and a storage error's holds
    # the whole request, so they get a plain one.
    Sentry.capture_exception(e, extra: { date: date, user_id: @user.id })
    "it couldn't be saved"
  end

  def source_inspiration
    @source_inspiration ||= Inspiration.find_or_create_by!(category: self.class::SOURCE) do |inspiration|
      inspiration.body = "Imported from #{self.class::SOURCE}"
    end
  end

  # One photo is attached as it is; several become a collage.
  def attach_photos!(entry, photo_paths)
    return if photo_paths.blank?

    collage = nil
    if photo_paths.many?
      collage = CollageGenerator.new(urls: photo_paths, user: @user, allow_local_paths: true).tempfile
    end

    if collage
      entry.image = collage
    else
      File.open(photo_paths.first, "rb") { |f| entry.image = f }
    end
  ensure
    if collage
      collage.close
      collage.unlink
    end
  end
end
