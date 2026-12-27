# frozen_string_literal: true

# Demo data for App Store screenshots of the iOS app (development only).
#
#   bundle exec rails ios:demo_account
#
# Creates (or resets) demo@dabble.ex / dabble-demo as a PRO account with a year of made-up
# entries, a few photos (Unsplash-licensed, from images.unsplash.com), and "On This Day" entries
# for today's date. Prints an access token for the iOS app's -DabbleDebugAccessToken
# launch argument so screenshot automation can skip the web sign-in sheet.
require "open-uri"

# A token for -DabbleDebugAccessToken. One that starts with "-" would be read as another launch
# argument (and the app would start signed out), so such a token is revoked and another made.
def ios_debug_token(app, user)
  loop do
    token = Doorkeeper::AccessToken.create!(application: app, resource_owner_id: user.id, scopes: MobileApp::SCOPE, expires_in: 1.day)
    return token unless token.plaintext_token.start_with?("-")

    token.revoke
  end
end

namespace :ios do
  desc "Create a demo PRO account with sample entries for iOS screenshots (development only)"
  task demo_account: :environment do
    abort "ios:demo_account only runs in development" unless Rails.env.development?

    user = User.find_or_initialize_by(email: "demo@dabble.ex")
    user.assign_attributes(password: "dabble-demo", first_name: "Alex", last_name: "Rivera",
                           plan: "PRO Monthly", send_timezone: "Mountain Time (US & Canada)",
                           send_time: "20:00", frequency: %w[Sun],
                           send_past_entry: true, past_filter: nil, way_back_past_entries: true)
    user.save!
    user.entries.destroy_all

    today = Time.current.in_time_zone(user.send_timezone).to_date
    photo = ->(id) { "https://images.unsplash.com/photo-#{id}?w=1600&h=1200&fit=crop&fm=jpg&q=80" }

    entries = [
      [today - 1, <<~HTML, "1426604966848-d7adac402bff"],
        <p>Finally made it to <strong>Yosemite</strong>. We started the Mist Trail before sunrise and had Vernal Fall almost to ourselves.</p>
        <p>Things I want to remember:</p>
        <ul><li>The rainbow in the spray halfway up</li><li>#Sam singing badly the entire descent</li><li>Cold sandwiches have never tasted better</li></ul>
        <p>Legs are wrecked. Heart is full. #hiking #travel</p>
      HTML
      [today - 2, <<~HTML, "1442512595331-e89e73853f31"],
        <p>Slow Saturday. Made pour-over with the beans from the farmers market and read on the porch until noon.</p>
        <p>I keep noticing how much better I feel on the days I don't check my phone first thing. <em>Note to self: keep the phone in the kitchen.</em></p>
      HTML
      [today - 4, <<~HTML, nil],
        <p>Big presentation went well. I was nervous all morning, but once I started talking it felt like a conversation instead of a performance.</p>
        <p>Maya pulled me aside afterwards and said it was the clearest version of the plan she's heard. Taking that one with me. #work #gratitude</p>
      HTML
      [today - 5, <<~HTML, "1583337130417-3346a1be7dee"],
        <p>Biscuit has discovered the heated blanket and will not be leaving it until spring. #Biscuit</p>
      HTML
      [today - 7, <<~HTML, nil],
        <p>Ran 5 miles without stopping for the first time since the injury. Slow, but steady.</p>
        <p>Three things I'm grateful for today:</p>
        <ol><li>A body that keeps healing</li><li>The crisp fall air</li><li>Dad calling just to say hi</li></ol>
      HTML
      [today - 9, <<~HTML, "1564890369478-c89ca6d9cde9"],
        <p>Rainy day. Tea, soup, and the last hundred pages of <em>The Overstory</em>. Some books make you want to go stand next to a tree for a while. Saved my favorite line at www.goodreads.com. #reading</p>
      HTML
      [today - 12, <<~HTML, nil],
        <p>Hard conversation with Jordan tonight. We didn't fix everything, but we listened to each other, which felt like the real win.</p>
      HTML
      [today - 15, <<~HTML, "1577069861033-55d04cec4ef5"],
        <p>Last farmers market of the season. Bought far too many raspberries and zero regrets. Made jam with Sam after dinner. #cooking</p>
      HTML
      [today - 19, <<~HTML, nil],
        <p>Started a pottery class! My first bowl looks more like an ashtray, but the instructor says that's how everyone starts. #newthings</p>
      HTML
      # A list inside a list: the app sets the inner one in under its item.
      [today - 21, <<~HTML, "1470770841072-f978cf4d019e"],
        <p>Planning the cabin weekend. The list so far:</p>
        <ol><li><div><b>Food</b></div><ol><li>Chili for Friday night</li><li>Pancake mix, and the good maple syrup from the farm stand up the road</li></ol></li><li><div><b>Games</b></div><ul><li>Cards</li><li>The puzzle nobody finished last year</li></ul></li></ol>
      HTML
      [today - 24, <<~HTML, "1432405972618-c60b0225b8f9"],
        <p>Day trip to the falls. The trail was muddy and the waterfall was <strong>roaring</strong> after all the rain. #hiking</p>
      HTML
      [today - 31, <<~HTML, nil],
        <p>Halloween. Forty-two trick-or-treaters, which is a neighborhood record. The dinosaur costume on the little one next door was the clear winner.</p>
      HTML
      [today - 38, <<~HTML, nil],
        <p>Quiet week. Mostly work and early nights. Sometimes the boring weeks are the ones that refill the tank.</p>
      HTML
      # Formatting the app's editor can't hold (a heading, a quote, a style): it opens simplified.
      [today - 45, <<~HTML, nil],
        <h2>Reading notes</h2>
        <blockquote>The best time to plant a tree was twenty years ago. The second best time is now.</blockquote>
        <p style="color: #555555">Worth remembering the next time I put something off.</p>
      HTML
      [today - 52, <<~HTML, "1601439678777-b2b3c56fa627"],
        <p>Norway, day 3. Hiked up to Preikestolen and sat at the edge for an hour. I don't think a photo can hold a view like that. #travel</p>
      HTML
      [today - 60, <<~HTML, "1507525428034-b723cf961d3e"],
        <p>Last beach day of the trip. Swam before breakfast, read under the umbrella, and watched the sun go down with the whole family on one towel. #travel</p>
      HTML
      [today - 75, <<~HTML, "1504674900247-0877df9cc836"],
        <p>Summer is winding down. Grateful for long evenings on the porch and for friends who show up with tomatoes from their garden.</p>
      HTML
      [today - 90, <<~HTML, "1519681393784-d120267933ba"],
        <p>Camped above the lake. No moon, so many stars it looked like someone spilled sugar across the sky. Saw two shooting stars before I fell asleep. #hiking</p>
      HTML
      [today - 120, <<~HTML, nil],
        <p>One year at the new job. I was so scared to make the leap, and it's turned out to be one of the best decisions I've made. #work</p>
      HTML
      [today - 1.year, <<~HTML, "1534351590666-13e3e96b5017"],
        <p>Bruges! Wandered the canals all afternoon and ate an unreasonable number of waffles. Sam says I'm "a waffle person now." I've accepted it. #travel</p>
      HTML
      [today - 2.years, <<~HTML, nil],
        <p>First snow of the year. Built a lopsided snowman and drank cocoa by the window. Biscuit ate the carrot nose. Some days are just simple and good. #Biscuit</p>
      HTML
      [today - 3.years, <<~HTML, nil],
        <p>Moved into the new apartment today. Boxes everywhere, no curtains yet, pizza on the floor. It already feels like home.</p>
      HTML
    ]

    entries.each do |date, body, photo_id|
      entry = user.entries.create!(date: date.to_s, body: body.strip)
      next unless photo_id

      begin
        # ImageUploader only fetches its own uploads by URL, so download the photo here and attach the file.
        Tempfile.create(["demo", ".jpg"], binmode: true) do |file|
          URI.parse(photo.call(photo_id)).open { |io| IO.copy_stream(io, file) }
          file.rewind
          entry.image = file
          entry.save!
        end
      rescue StandardError => e
        # Usually missing/expired AWS credentials in .env; the entry is still useful without its photo.
        warn "Skipped photo for #{date}: #{e.class}: #{e.message.lines.first&.strip}"
        entry.reload
      end
    end

    # A song on the slow Saturday (stored as Entry#find_songs would, without asking Spotify).
    user.entries.where(date: (today - 2).all_day).first&.update_column(:songs, [
      { "spotify_id" => "0VjIjW4GlUZAMYd2vXMi3b", "title" => "Blinding Lights", "artists" => ["The Weeknd"] }
    ])

    # And two on the jam-making evening, for the Playlist.
    user.entries.where(date: (today - 15).all_day).first&.update_column(:songs, [
      { "spotify_id" => "003vvx7Niy0yvhvHt4a68B", "title" => "Mr. Brightside", "artists" => ["The Killers"] },
      { "spotify_id" => "2grjqo0Frpf2okIBiifQKs", "title" => "September", "artists" => ["Earth, Wind & Fire"] }
    ])

    # One each on a few more days, so the Journal's Songs view fills a screen (App Store screenshot 9).
    { 1 => ["6dGnYIeXmHdcikdzNNDMm2", "Here Comes The Sun", "The Beatles"],
      9 => ["4fbvXwMTXPWaFyaMWUm9CR", "Holocene", "Bon Iver"],
      21 => ["451GvHwY99NKV4zdKPRWmv", "Banana Pancakes", "Jack Johnson"],
      24 => ["3JvrhDOgAt6p7K8mDyZwRd", "Riptide", "Vance Joy"],
      52 => ["0ofHAoxe9vBkTCp2UQIavz", "Dreams", "Fleetwood Mac"] }.each do |days_ago, (id, title, artist)|
      user.entries.where(date: (today - days_ago).all_day).first&.update_column(:songs, [
        { "spotify_id" => id, "title" => title, "artists" => [artist] }
      ])
    end

    # A dated hashtag (like a pet's or kid's birthday): the app shows how old Biscuit was on each entry.
    user.original_hashtags.destroy_all
    user.original_hashtags.create!(tag: "Biscuit", date: today - 3.years - 5.months)

    # Today's prompt comes from the writing-prompt Inspirations, which db:seed fills with Faker text.
    # Short enough for one line in the composer's Writing ideas, so the day's events fit under it.
    prompts = ["Who did you feel grateful for today?", "What made you smile today?",
               "What do you want to remember?", "What surprised you today?",
               "What are you looking forward to?", "What did you learn today?",
               "Where did you find calm today?", "What would make tomorrow good?"]
    existing = Inspiration.writing_prompts.order(:id).to_a
    prompts.each_with_index do |body, i|
      existing[i] ? existing[i].update!(body: body) : Inspiration.create!(category: "Question", body: body)
    end
    existing.drop(prompts.size).each_with_index { |row, i| row.update!(body: prompts[i % prompts.size]) }

    app = MobileApp.ensure_application!
    Doorkeeper::AccessToken.where(resource_owner_id: user.id, application_id: app.id).update_all(revoked_at: Time.current)
    token = ios_debug_token(app, user)

    puts "Demo account: demo@dabble.ex / dabble-demo (#{user.entries.count} entries, #{user.entries.only_images.count} with photos)"
    puts "Access token (1 day): #{token.plaintext_token}"
  end

  desc "PRO account with no entries or hashtags (UI test for first-time hashtag suggestions); prints a token"
  task empty_account: :environment do
    abort "ios:empty_account only runs in development" unless Rails.env.development?

    user = User.find_or_initialize_by(email: "empty-demo@dabble.ex")
    user.password = "dabble-empty-demo" if user.new_record?
    user.plan = "PRO Monthly"
    user.save!
    user.entries.destroy_all
    user.original_hashtags.destroy_all

    app = MobileApp.ensure_application!
    token = ios_debug_token(app, user)
    puts "Empty account: empty-demo@dabble.ex"
    puts "Access token (1 day): #{token.plaintext_token}"
  end

  desc "Free account (UI tests for PRO-only controls); prints a token"
  task free_account: :environment do
    abort "ios:free_account only runs in development" unless Rails.env.development?

    user = User.find_or_initialize_by(email: "free-demo@dabble.ex")
    user.password = "dabble-free-demo" if user.new_record?
    user.assign_attributes(plan: "Free", send_timezone: "Mountain Time (US & Canada)", send_time: "20:00", frequency: %w[Sun])
    user.save!
    # One entry, for the entry controls (free accounts can delete, not edit).
    user.entries.destroy_all
    user.entries.create!(date: (Time.current.in_time_zone(user.send_timezone).to_date - 1).to_s,
                         body: "<p>A quiet walk after dinner. #evening</p>")

    app = MobileApp.ensure_application!
    token = ios_debug_token(app, user)
    puts "Free account: free-demo@dabble.ex"
    puts "Access token (1 day): #{token.plaintext_token}"
  end
end
