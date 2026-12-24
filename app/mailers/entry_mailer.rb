class EntryMailer < ActionMailer::Base
  # Longer mailto: links get cut short or refused by some mail apps (Outlook, Android).
  MAX_MAILTO = 1_800

  helper.extend(ApplicationHelper)
  helper EntriesHelper

  def send_entry(user, random_inspiration, options = {})
    @send_day = options[:send_day].presence || Time.now.in_time_zone(user.send_timezone)
    @random_inspiration = random_inspiration
    @user = user
    @user.increment!(:emails_sent)
    @user.update_columns(last_sent_at: Time.now)
    # "You've written 35 entries in 2026." Skipped in January, when the
    # count is too small to mean much.
    if @send_day.month > 1
      send_date = @send_day.to_date
      @entries_this_year = user.entries.where(date: send_date.beginning_of_year.beginning_of_day..send_date.end_of_day).count
    end
    @random_entry = user.random_entry(@send_day.strftime('%Y-%m-%d'))
    # With the past entry itself left out of the email (an email stays in an inbox): just how
    # many there are from this day in past years, without the words left out of past entries.
    # It links to Today, which lists them on PRO and says they're part of PRO otherwise.
    # And with "only the past year" on (PRO), only last year's: what the push reminder and
    # the widget go by too.
    unless user.send_past_entry?
      on_this_day = Api::OnThisDay.entries(user, today: @send_day.to_date)
      on_this_day = on_this_day.select { |entry| entry.date.to_date >= @send_day.to_date - 1.year } if user.is_pro? && user.way_back_past_entries == false
      ids = on_this_day.map(&:id)
      @past_entries_on_this_day = ids.any? ? user.random_entries.unscope(:order).where(id: ids).count : 0
    end
    reminder_template(user)
    if @random_entry.present?
      @random_entry_image_url = @random_entry.image_url_cdn(expires: :email)
      @random_entry_image_link = photo_tap_url(@random_entry)
    end

    email = mail  from: "Dabble me. <#{user.user_key}@#{ENV['SMTP_DOMAIN']}>",
                  to: "#{user.cleaned_to_address}",
                  subject: "It's #{@send_day.strftime('%A, %b %-d')}. How was your day?",
                  html: render_to_string('entry_mailer/send_entry', formats: [:html]).to_str,
                  text: render_to_string('entry_mailer/send_entry', formats: [:text]).to_str

    email.mailgun_options = { tag: 'Entry' }
  end

  def image_error(user, entry, type, errors)
    @entry = entry
    @user = user
    @type = type
    @errors = errors
    set_reply_headers(entry)
    email = mail  from: "Dabble me. <#{user.user_key}@#{ENV['SMTP_DOMAIN']}>",
                  to: "#{user.cleaned_to_address}",
                  bcc: ["hello@#{ENV['MAIN_DOMAIN']}"],
                  subject: "#{type.capitalize} Image Error Re: #{subject(entry)}",
                  html: render_to_string('entry_mailer/image_error', formats: [:html]).to_str
    email.mailgun_options = { tag: "Entry Image Error" }
  end

  private

  # Where a tap on the past entry's photo goes. An email outlives a photo link that expires, so
  # once links do (PhotoLink), it's the entry's page.
  def photo_tap_url(entry)
    photo = entry.image_url_cdn(cloudflare: false)
    return photo if photo.blank? || !PhotoLink.configured?

    day_entry_url(year: entry.date.year, month: entry.date.month, day: entry.date.day)
  end

  # Settings → Entry templates → Reminder emails: a link that starts a new email to the posting
  # address with the template in it. Only the link, never the headings: a reply's quoted part
  # is trimmed away (EmailReplyTrimmer), and any answers typed inside it with it.
  def reminder_template(user)
    template = EntryTemplates.reminder_template(user)
    return if template.nil? || template["runs"].blank?

    mailto = "mailto:#{user.user_key}@#{ENV.fetch('SMTP_DOMAIN', nil)}" \
             "?subject=#{ERB::Util.url_encode(@send_day.strftime('%Y-%m-%d'))}" \
             "&body=#{ERB::Util.url_encode("#{EntryTemplates.plain_text(template['runs']).strip}\n")}"
    # A long one would make a link mail apps cut short or refuse: then there's no link.
    return if mailto.length > MAX_MAILTO

    @reminder_template_name = template["name"]
    @reminder_template_mailto = mailto
  end

  def subject(entry)
    if entry.date.after?(6.months.ago)
      entry.original_email&.dig("headers", "Subject")&.gsub("Re: ", "")&.presence || "Entry for #{entry.date.strftime('%A, %b %-d, %Y')}"
    else
      "Entry for #{entry.date.strftime('%A, %b %-d, %Y')}"
    end
  end

  def set_reply_headers(entry)
    return unless entry.present? && entry.original_email.present?

    # Header must first be nullified before being reset
    headers["In-Reply-To"] = nil
    headers["References"] = nil

    message_id = entry.original_email&.dig("headers", "Message-ID")
    reply_to = entry.original_email&.dig("headers", "In-Reply-To")
    references = entry.original_email&.dig("headers", "References")
    message_ids = [message_id, reply_to, references].flatten.compact
    headers["In-Reply-To"] = message_id
    headers["References"] = message_ids&.join(" ")
  end
end
