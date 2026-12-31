# frozen_string_literal: true

# Replacing the encryption keys. The order matters: AGENTS.md, "Replacing the encryption keys".
namespace :encryption do
  print_counts = lambda do |counts|
    counts.each do |model, columns|
      columns.each do |column, count|
        puts "  #{"#{model}.#{column}".ljust(36)} first: #{count.first.to_s.ljust(9)} " \
             "second: #{count.second.to_s.ljust(9)} unreadable: #{count.unreadable}"
        puts "    unreadable ids: #{count.unreadable_ids.join(', ')}" if count.unreadable_ids.any?
      end
    end
  end

  desc "Count what each set of encryption keys wrote (reads everything, changes nothing)"
  task status: :environment do
    EncryptionKeySwap.key_codes.each do |set, codes|
      puts "#{set.to_s.capitalize} keys: #{codes.values.all? ? codes.map { |kind, code| "#{kind} #{code}" }.join(', ') : 'not set'}"
    end
    print_counts.call(EncryptionKeySwap.tally)
  end

  desc "Start re-encrypting everything with the first keys, in the background"
  task reencrypt: :environment do
    abort "The second encryption keys are not set. Nothing to do." unless SecondEncryptionKeys.set?

    EncryptionKeySwapWorker.perform_async
    puts "Started. Watch it with `rake encryption:status`; running this again is safe."
  end

  desc "Check that nothing needs the second keys, so that they can be removed"
  task finish: :environment do
    print_counts.call(EncryptionKeySwap.finish!)
    puts "Done. The second encryption keys can be removed."
  rescue EncryptionKeySwap::NotReady => e
    abort e.message
  end
end
