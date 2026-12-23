class ImportTrailmixJob < ActiveJob::Base
  queue_as :default

  def perform(user_id, upload_key)
    @user = User.find(user_id)
    ImportUploadStore.open(upload_key) { |path| import_trailmix_entries(path) }
  end

  # Imports one Trailmix entry; returns an error to report, or nil. A day already in the journal
  # is skipped (so importing twice adds nothing); a second entry for a day in this file joins
  # the first.
  def import_trailmix_entry(entry, imported_days)
    body = unfold_paragraphs(entry['body'])
    body = ActionController::Base.helpers.simple_format(body)
    body.gsub!(/\A(\<p\>\<\/p\>)/, '')
    body.gsub!(/(\<p\>\<\/p\>)\z/, '')
    date = entry['date']
    day = trailmix_day(date)
    return date.to_s if day.nil?
    return "Entry already exists for #{date}" if @user.existing_entry(day) && !imported_days.include?(day)

    imported_days << day
    date unless @user.add_entry_to_day(day, body, inspiration_id: 68).persisted?
  end

  def trailmix_day(date)
    Date.parse(date.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  def import_trailmix_entries(file)
    json_data = JSON.parse(File.read(file))
    errors = []
    imported_days = Set.new
    json_data.each do |entry|
      error = import_trailmix_entry(entry, imported_days)
      errors << error if error
    end

    errors_for_mailer = ""
    if errors.present?
      Sentry.capture_message("Errors while importing trailmix entries", level: :info, extra: { errors: errors })
      errors_for_mailer = "There were errors while importing the entries: #{errors.join(', ')}."
    end

    ActionMailer::Base.mail(
      from: "Dabble Me Support <hello@#{ENV['MAIN_DOMAIN']}>",
      to: @user.email,
      subject: "Import of Trailmix.life entries is complete",
      content_type: "text/html",
      body: "Import of Trailmix.life entries is complete. You can view them at #{::Rails.application.routes.url_helpers.entries_url(ActionMailer::Base.default_url_options)}. #{errors_for_mailer}"
    ).deliver_later
  rescue JSON::ParserError, NoMethodError => e
    Sentry.capture_exception(e)
  end

  def unfold_paragraphs(body)
    return nil unless body.present?
    text  = ''
    body.split(/\n/).each do |line|
      if /\S/ !~ line
        text << "\n\n"
      else
        if line.length < 60 || /^(\s+|[*])/ =~ line
          text << (line.rstrip + "\n")
        else
          text << (line.rstrip + ' ')
        end
      end
    end
    text.gsub("\n\n\n", "\n\n")
  end
end
