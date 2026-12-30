# frozen_string_literal: true

# One save from the iPhone app, by the key the app gave it. The app keeps an entry it couldn't
# send and tries again later, and it can't always tell a save that never arrived from one whose
# answer got lost. The key says: the same one twice is the same save, and changes nothing.
#
# It holds no words. `entry` is empty once that entry has been deleted, or merged into another.
class EntrySubmission < ActiveRecord::Base
  KEY_FORMAT = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

  # The day got an entry (from an email, say) while this one was being saved: trying again adds to it.
  class DayTaken < StandardError; end

  belongs_to :user
  belongs_to :entry, optional: true

  # Runs the block, which saves an entry and returns it (or nil when it couldn't), at most once
  # for the key. Returns [submission, whether it had already been saved]; the submission is nil
  # when the block saved nothing. Both are kept or neither is, so a key is never used up by a
  # save that failed.
  def self.once(user, key)
    earlier = find_by(user: user, client_key: key)
    return [earlier, true] if earlier

    submission = nil
    transaction(requires_new: true) do
      # First, so a second request with this key waits here for the first one to finish.
      submission = create!(user: user, client_key: key)
      if (entry = yield)
        submission.update!(entry: entry)
      else
        submission = nil
        raise ActiveRecord::Rollback
      end
    end
    [submission, false]
  rescue ActiveRecord::RecordNotUnique
    earlier = find_by(user: user, client_key: key)
    raise DayTaken unless earlier

    [earlier, true]
  end
end
