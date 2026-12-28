# frozen_string_literal: true

# The daily reminder on an Android phone: a notification with the day's prompt, sent through the
# browser's own push service at the hour the writer picked (SendPushRemindersWorker). Each browser
# turns it on for itself in Settings, and it belongs to that browser's sign-in (UserSession), so
# signing the phone out, from there or from the Sessions list, ends it (the database's cascade).
#
# Only on Android: iPhones have the app, which schedules its own.
class PushReminder < ActiveRecord::Base
  # The push services of Android's browsers: Google's (Chrome, Edge, Samsung Internet) and
  # Mozilla's (Firefox). The address comes from the browser and our server posts to it, so it can
  # only be one of these, or anyone could have us call an address of their choosing.
  PUSH_HOSTS = %w[fcm.googleapis.com updates.push.services.mozilla.com].freeze
  # A phone that's off gets it when it's back on, unless that's hours later.
  LIFETIME = 3.hours
  TIMEOUTS = { open_timeout: 5, read_timeout: 5, ssl_timeout: 5 }.freeze

  belongs_to :user
  belongs_to :user_session

  encrypts :endpoint, :p256dh_key, :auth_key

  before_validation :set_endpoint_digest

  validates :hour, inclusion: { in: 0..23 }
  validates :endpoint, length: { maximum: 2000 }
  validate :endpoint_is_a_push_service
  validate :keys_are_well_formed

  class << self
    # Off until both keys are set (AGENTS.md, "Daily reminder on Android").
    def configured?
      vapid_public_key.present? && ENV["VAPID_PRIVATE_KEY"].present?
    end

    # Browsers refuse it with the "=" that Base64 can end in.
    def vapid_public_key
      ENV["VAPID_PUBLIC_KEY"].to_s.strip.delete("=").presence
    end

    def offered_to?(request)
      configured? && UserAgentLabel.parse(request.user_agent)[:os] == "Android"
    end

    # Turns it on for a signed-in browser, or changes its hour. A browser that signed in again
    # without signing out has the same address under its old sign-in: that one goes.
    def turn_on(user_session, attributes)
      transaction do
        reminder = find_or_initialize_by(user_session: user_session)
        reminder.assign_attributes(attributes.merge(user: user_session.user))
        if reminder.valid?
          where(endpoint_digest: reminder.endpoint_digest).where.not(id: reminder.id).delete_all
          reminder.save
        end
        reminder
      end
    end
  end

  # The writer's day, in the account's time zone: the one the emails and Today go by.
  def local_time
    Time.current.in_time_zone(user.send_timezone.presence || "UTC")
  end

  # At its hour, once a day, and not when the day is already written.
  def due?
    now = local_time
    now.hour == hour && last_sent_on != now.to_date && !user.entries.exists?(date: now.to_date.all_day)
  end

  # Marked as sent first, so a job that runs twice can't notify twice. False if it already was.
  # A phone that turned notifications off, or no longer has the browser, is forgotten.
  def deliver
    today = local_time.to_date
    claimed = self.class.where(id: id).where("last_sent_on IS DISTINCT FROM ?", today).update_all(last_sent_on: today)
    return false if claimed.zero?

    push(message(today))
    true
  rescue WebPush::ExpiredSubscription, WebPush::InvalidSubscription
    destroy
    false
  end

  # What the notification says and opens. It shows on a lock screen, so nothing from the journal.
  def message(day)
    prompt = Inspiration.for_day(day)
    routes = Rails.application.routes.url_helpers
    return { title: "How was your day?", body: "Take a minute to write it down in Dabble Me.", url: routes.new_entry_path(day: day.iso8601) } unless prompt

    { title: "Today's prompt", body: Nokogiri::HTML.fragment(prompt.body).text.squish,
      url: routes.new_entry_path(day: day.iso8601, prompt: prompt.id, answer: 1) }
  end

  private

  def push(message)
    WebPush.payload_send(
      message: message.to_json, endpoint: endpoint, p256dh: p256dh_key, auth: auth_key,
      vapid: { subject: "https://dabble.me", public_key: self.class.vapid_public_key, private_key: ENV["VAPID_PRIVATE_KEY"].strip },
      # Without "high", a phone that's asleep holds it until it next wakes up.
      ttl: LIFETIME.to_i, urgency: "high", **TIMEOUTS
    )
  end

  def set_endpoint_digest
    self.endpoint_digest = OpenSSL::Digest::SHA256.hexdigest(endpoint.to_s)
  end

  def endpoint_is_a_push_service
    uri = URI.parse(endpoint.to_s)
    return if uri.is_a?(URI::HTTPS) && uri.port == 443 && uri.userinfo.nil? && PUSH_HOSTS.include?(uri.host)

    errors.add(:endpoint, "isn't a push service we know")
  rescue URI::InvalidURIError
    errors.add(:endpoint, "isn't a push service we know")
  end

  # A point on the P-256 curve (65 bytes) and a 16-byte secret, which the message is encrypted with.
  def keys_are_well_formed
    errors.add(:p256dh_key, "is invalid") unless decoded_size(p256dh_key) == 65
    errors.add(:auth_key, "is invalid") unless decoded_size(auth_key) == 16
  end

  def decoded_size(key)
    Base64.urlsafe_decode64(key.to_s).bytesize
  rescue ArgumentError
    nil
  end
end
