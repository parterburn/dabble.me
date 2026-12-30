# frozen_string_literal: true

# What Settings and the list down its side (shared/_settings_nav) show of the writer's own.
module SettingsHelper
  # Beside Templates down the side of Settings. None on a Free account.
  def templates_count
    current_user.is_pro? ? (EntryTemplates.list(current_user.app_settings_hash) || []).size : 0
  end

  # Settings has its Past entry filters card once one of these applies to the journal.
  def past_entry_filters?
    past_words_filter? || past_year_filter?
  end

  # Words to leave out: once there are a few entries for a past one to be picked from.
  def past_words_filter?
    return @past_words_filter if defined?(@past_words_filter)

    @past_words_filter = current_user.entries.count > 5
  end

  # Only the past year: for a journal that goes back further.
  def past_year_filter?
    return @past_year_filter if defined?(@past_year_filter)

    @past_year_filter = current_user.is_pro? && current_user.entries.exists?(date: ...1.year.ago)
  end
end
