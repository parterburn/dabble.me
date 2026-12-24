# frozen_string_literal: true

# Runs an importer over an uploaded file and emails the person how it went. A
# subclass names its SOURCE, its IMPORTER and the EXPORT_NAME to ask for when
# the file can't be read.
class ImportUploadJob < ActiveJob::Base
  NOUN = "entry"

  queue_as :default

  retry_on ImportUploadStore::Unavailable, wait: 2.minutes, attempts: 5 do |job, error|
    job.give_up(error)
  end

  def perform(user_id, upload_key)
    @user = User.find(user_id)
    result = nil
    result = ImportUploadStore.open(upload_key) do |path|
      self.class::IMPORTER.new(user: @user, path: path).import!
    end
    # The entries are saved and the upload is already deleted, so a mail error
    # here must not be reported as a failed import.
    deliver_completion_email(result)
  rescue ImportUploadStore::Unavailable
    raise
  rescue StandardError => e
    give_up(e) unless result
    Sentry.capture_exception(e, extra: { user_id: user_id }) if result
  end

  # Reports an import that won't be tried again.
  def give_up(error)
    user_id, upload_key = arguments
    @user ||= User.find_by(id: user_id)
    Sentry.capture_exception(error, extra: { user_id: user_id, upload_key: upload_key })
    deliver_failure_email(error)
  end

  private

  def source
    self.class::SOURCE
  end

  def deliver_completion_email(result)
    parts = []
    parts << "Your #{source} import is finished: #{ActionController::Base.helpers.pluralize(result.imported, self.class::NOUN)} added."
    parts << "See your journal at #{::Rails.application.routes.url_helpers.entries_url(ActionMailer::Base.default_url_options)}."
    parts << report(result.skipped, "Skipped", "import skipped entries")
    parts << report(result.errors, "Errors", "import errors")

    deliver("#{source} import is complete", parts.compact.join(" "))
  end

  # Messages can hold file names, which the person's entry titles go into, so
  # they are escaped for the email and only counted in Sentry.
  def report(messages, label, event)
    return if messages.blank?

    Sentry.capture_message("#{source} #{event}", level: :info, extra: { count: messages.size, user_id: @user.id })
    "#{label}: #{ERB::Util.html_escape(messages.join('; '))}."
  end

  def deliver_failure_email(error)
    return unless @user

    deliver("#{source} import failed",
            "Your #{source} import could not be completed (#{ERB::Util.html_escape(error.message)}). " \
            "Please try again with #{self.class::EXPORT_NAME}, or reply to this email for help.")
  end

  def deliver(subject, body)
    ActionMailer::Base.mail(
      from: "Dabble Me Support <hello@#{ENV.fetch('MAIN_DOMAIN', nil)}>",
      to: @user.email,
      subject: subject,
      content_type: "text/html",
      body: body
    ).deliver_later
  end
end
