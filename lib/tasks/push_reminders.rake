namespace :push_reminders do
  # The pair that signs the daily reminder on Android (PushReminder), to set on the web and worker
  # services. Made once: new ones end every reminder that's on.
  desc "Print a new VAPID_PUBLIC_KEY and VAPID_PRIVATE_KEY"
  task keys: :environment do
    key = WebPush.generate_key
    puts "VAPID_PUBLIC_KEY=#{key.public_key}"
    puts "VAPID_PRIVATE_KEY=#{key.private_key}"
  end
end
