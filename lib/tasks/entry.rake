namespace :entry do
  require 'csv'

  # Days with more than one entry (from before Entry refused a second). Changes nothing.
  # railway run --service worker bundle exec rake entry:duplicate_days
  desc "Count days that have more than one entry"
  task duplicate_days: :environment do
    merger = DuplicateDayMerger.new(user_ids: ENV["USER_ID"]&.split(","))
    report = merger.report
    puts "#{report[:days]} day(s) with more than one entry, across #{report[:users]} account(s); #{report[:extra_entries]} extra entr(ies)."
    merger.days.first(50).each { |user_id, date, count| puts "  user #{user_id}  #{date}  #{count} entries" }
  end

  # Merges each such day into one entry (see DuplicateDayMerger). Prints what it would do unless
  # APPLY=yes. USER_ID=1,2 limits it to those accounts.
  # railway run --service worker bundle exec rake entry:merge_duplicate_days USER_ID=1
  # railway run --service worker bundle exec rake entry:merge_duplicate_days USER_ID=1 APPLY=yes
  desc "Merge days that have more than one entry into one entry (APPLY=yes to change anything)"
  task merge_duplicate_days: :environment do
    apply = ENV["APPLY"] == "yes"
    results = DuplicateDayMerger.new(user_ids: ENV["USER_ID"]&.split(",")).merge!(apply: apply)
    results.each do |r|
      puts "user #{r.user_id}  #{r.date}  keep #{r.kept_id}  merge #{r.merged_ids.inspect}  #{r.status}#{"  (#{r.note})" if r.note}"
    end
    puts "#{results.count { |r| r.status == 'merged' }} merged, #{results.count { |r| r.status != 'merged' && r.status != 'would merge' }} not, of #{results.size}."
    puts "Nothing changed. Run again with APPLY=yes to merge." unless apply
  end

  # TRIGGERED MANUALLY
  # railway run --service worker bundle exec rake "entry:resend_daily_pro_users[2024-01-01]"
  task :resend_daily_pro_users, [:send_date] => :environment do |t, args|
    send_day = Date.parse(args[:send_date] || Time.current.in_time_zone("America/Denver").to_date.to_s)
    users = User.daily_emails.pro_only.subscribed_to_emails.not_just_signed_up.select { |user| user.last_sent_at.before?(24.hours.ago) }
    random_inspiration = Inspiration.random

    users.each do |user|
      EntryMailer.send_entry(user, random_inspiration, { send_day: send_day }).deliver_now
      send_time = DateTime.parse("#{send_day} #{user.send_time}")
      user.update_columns(last_sent_at: send_time)
    end
  end

  # TRIGGERED MANUALLY
  # railway run --service worker bundle exec rake "entry:resend_for_hour[2026-04-18,2]"
  task :resend_for_hour, [:send_date, :hours_ago] => :environment do |t, args|
    hours_ago = (args[:hours_ago] || 0).to_i
    send_day = Date.parse(args[:send_date] || Time.current.in_time_zone("America/Denver").to_date.to_s)

    resend_users = User.all.select { |u| u.is_pro? && u.frequency.include?(send_day.strftime("%a")) && Time.now.in_time_zone(u.send_timezone).hour - u.send_time.hour == hours_ago }

    # confirm requesting user is in array
    resend_users.size
    resend_users.select { |u| u.email == "user@host.com" }

    # resend to selected users
    random_inspiration = Inspiration.random
    sent_in_hour = 0
    resend_users.each do |user|
      begin
        EntryMailer.send_entry(user, random_inspiration, { send_day: send_day }).deliver_now
        sent_in_hour += 1
      rescue => error
        Sentry.set_user(id: user.id, email: user.email)
        Sentry.capture_exception(error, extra: { sent_in_hour: sent_in_hour })
      end
    end
  end

  # TRIGGERED MANUALLY
  # rake entry:send_entries_test
  task :send_entries_test => :environment do
    user = User.where(:email=>"admin@dabble.ex").first
    EntryMailer.send_entry(user, Inspiration.random).deliver_now
  end

  # TRIGGERED MANUALLY
  # railway run --service worker bundle exec rake "entry:stats[2025]"
  task :stats, [:year] => :environment do |_, args|
    year = args[:year]
    # Ensure the year argument is provided
    if year.nil?
      raise ArgumentError, "Year argument is required"
    end

    # Stats for 2015
    # 3,872 users created
    # 87,572 entries created
    # 5,017,056 total words
    # 150.4 avg words
    # 28,602,926 characters
    # 857.30 avg characters per post (6.1 tweets)
    # 171,919 were the word "I"

    # Stats for 2016
    # Users created: 1,068
    # Entries created in 2016: 31,832
    # Entries for 2016: 26,032
    # Total words: 4,331,103
    # Avg words per post: 166.37611401352183
    # Total characters: 23,932,366
    # Avg characters per post: 919 (7 tweets)
    # Most Frequent Words: [[\"i\", 163045], [\"and\", 151757], [\"to\", 132691], [\"the\", 130053], [\"a\", 85094], [\"was\", 60419], [\"it\", 54396], [\"of\", 50351], [\"in\", 48510], [\"for\", 42713]]

    # Stats for 2017
    # Users created: 513
    # Entries created in 2017: 26,392
    # Entries for 2017: 23,114
    # Total words: 4,045,874.0
    # Avg words per post: 175.03997577225923
    # Total characters: 22,437,002
    # Avg characters per post: 970 (3.5 280-char tweets)
    # Most Frequent Words: [[\"i\", 151631], [\"and\", 140573], [\"to\", 125157], [\"the\", 124716], [\"a\", 80018], [\"was\", 56392], [\"it\", 50724], [\"of\", 49439], [\"in\", 46545], [\"for\", 42304]]

    # Stats for 2018
    # Users created: 901
    # Entries created in 2018: 21,509
    # Entries for 2018: 21,140
    # Total words: 3,552,505.0
    # Avg words per post: 168.04659413434248
    # Total characters: 19,061,343
    # Avg characters per post: 901 (4 tweets)
    # Most Frequent Words: [[\i\, 133825], [\and\, 117189], [\the\, 116093], [\to\, 113897], [\a\, 72836], [\was\, 47318], [\it\, 45627], [\of\, 44308], [\in\, 40273], [\for\, 36509]]

    # Stats for 2019
    # Users created: 971
    # Entries created in 2019: 24,204
    # Entries for 2019: 23,132
    # Total words: 4,234,862.0
    # Avg words per post: 183.07375064845235
    # Total characters: 22,842,453
    # Avg characters per post: 987 (4 tweets)
    # Most Frequent Words: [[i, 151025], [and, 137508], [to, 134428], [the, 132003], [a, 85921], [of, 55016], [it, 53363], [was, 52440], [in, 47202], [that, 45034]]

    # Stats for 2020
    # Users created: 269
    # Entries created in 2020: 22,478
    # Entries for 2020: 22,239
    # Total words: 4,442,511.0
    # Avg words per post: 199.76217455820856
    # Total characters: 23,963,690
    # Avg characters per post: 1,077 (4 tweets)
    # Most Frequent Words: [[i, 160271], [and, 139689], [the, 138717], [to, 135745], [a, 86025], [of, 62351], [it, 55065], [in, 51949], [that, 50410], [was, 45351]]

    # "****************************************************************************************************"
    # "STATS FOR 2021"
    # "****************************************************************************************************"
    # "Users created: 1,197"
    # "Entries created in 2021: 24,338"
    # "Entries for 2021: 22,833"
    # "Total words: 4,594,465.0"
    # "Avg words per post: 201.22038277931065"
    # "Total characters: 24,948,169"
    # "Avg characters per post: 1,092 (4 tweets)"
    # "Most Frequent Words: [[\"i\", 159901], [\"and\", 138881], [\"the\", 138583], [\"to\", 135939], [\"a\", 86781], [\"of\", 59413], [\"it\", 55672], [\"in\", 51007], [\"that\", 49711], [\"was\", 45889]]"
    # "****************************************************************************************************"

    # "****************************************************************************************************"
    # "STATS FOR 2022"
    # "****************************************************************************************************"
    # "Users created: 2,464"
    # "Entries created in 2022: 30,390"
    # "Entries for 2022: 28,517"
    # "Total words: 5,676,800.0"
    # "Avg words per post: 199.06722305992918"
    # "Total characters: 31,437,428"
    # "Avg characters per post: 1,102 (4 tweets)"
    # "Most Frequent Words: [[\"i\", 185,020], [\"the\", 161,366], [\"and\", 157113], [\"to\", 154285], [\"a\", 103471], [\"of\", 66401], [\"it\", 64570], [\"in\", 56865], [\"that\", 55433], [\"was\", 55375]]"
    # "****************************************************************************************************"

    # "****************************************************************************************************"
    # "STATS FOR 2023"
    # "****************************************************************************************************"
    # "Users created: 3,198"
    # "Entries created in 2023: 33,427"
    # "Entries for 2023: 32,763"
    # "Total words: 6,002,827.0"
    # "Avg words per post: 183.21969905075846"
    # "Total characters: 32,782,265"
    # "Avg characters per post: 1,000 (4 tweets)"
    # "Most Frequent Words:"
    # i: 216,727

    # "****************************************************************************************************"
    # "STATS FOR 2024"
    # "****************************************************************************************************"
    # "Users created: 3,298"
    # "Entries created in 2024: 41,815"
    # "Entries for 2024: 40,437"
    # "Total words: 7,324,119"
    # "Avg words per post: 181.12419318940573"

    # "****************************************************************************************************"
    # "STATS FOR 2025"
    # "****************************************************************************************************"
    # "Users created: 1,493"
    # "Entries created in 2025: 45,218"
    # "Entries for 2025: 38,634"
    # "Total words: 7,572,531"
    # "Avg words per post: 196.00691101102655"

    p "*"*100
    p "STATS FOR #{year}"
    p "*"*100

    extend ActionView::Helpers::NumberHelper
    start_date = Date.new(year.to_i, 1, 1)
    end_date = Date.new(year.to_i, 12, 31)

    all_entries = Entry.where(date: start_date..end_date)
    entries_bodies = all_entries.map(&:text_body).join(" ")

    tokenizer = WordsCounted::Tokeniser.new(entries_bodies).tokenise(exclude: Entry::WORDS_NOT_TO_COUNT)
    total_words = tokenizer.count

    avg_words = total_words.to_f / all_entries.count
    # total_chars = entries_bodies.length
    # avg_chars = total_chars.to_f / all_entries.count
    # avg_tweets_per_post = ((avg_chars).to_f / 280).ceil

    p "Users created: #{number_with_delimiter(User.where(created_at: start_date..end_date).count)}"
    p "Entries created in #{year}: #{number_with_delimiter(Entry.where(created_at: start_date..end_date).count)}"
    p "Entries for #{year}: #{number_with_delimiter(all_entries.count)}"
    p "Total words: #{number_with_delimiter(total_words)}"
    p "Avg words per post: #{number_with_delimiter(avg_words)}"
    # p "Total characters: #{number_with_delimiter(total_chars)}"
    # p "Avg characters per post: #{number_with_delimiter(avg_chars)} (#{avg_tweets_per_post} tweets)"

    # counter = WordsCounted.count(entries_bodies)
    # most_frequent = counter.token_frequency.first(400).select { |w| !Entry::COMMON_WORDS.include?(w[0]) }.first(40).map { |w| "#{w[0]}: #{number_with_delimiter(w[1])}" }
    # p "Most Frequent Words:"
    # puts most_frequent
    # p "*"*100
  end

  # railway run --service worker bundle exec rake "entry:stats_by_user[2025]"
  task :stats_by_user, [:year] => :environment do |_, year:|
    csv_data = CSV.generate(col_sep: "\t") do |csv|
      csv << ["USER_ID", "EMAIL", "FNAME", "LNAME", "#{year}_ENTRY", "#{year}_WORD"]

      start_date = Date.new(year.to_i, 1, 1)
      end_date = Date.new(year.to_i, 12, 31)

      user_ids_with_entries = User.joins(:entries)
                                  .where(entries: { date: start_date..end_date })
                                  .group("users.id")
                                  .having("count(entries.id) >= 2")
                                  .select(:id)

      User.where(id: user_ids_with_entries).find_each do |user|
        user_entries = user.entries.where(date: start_date..end_date)

        entries_bodies = user_entries.map(&:text_body).join(" ")
        tokenizer = WordsCounted::Tokeniser.new(entries_bodies).tokenise(exclude: Entry::WORDS_NOT_TO_COUNT)
        total_words = tokenizer.count

        avg_words = total_words.to_f / user_entries.count
        csv << [
          user.id,
          user.email,
          user.first_name,
          user.last_name,
          user_entries.count,
          avg_words.round(0)
        ]
      end
    end;nil
    p "*"*100
    p "DATA BY USER"
    p "*"*100
    puts csv_data
    p "*"*100
  end

end
