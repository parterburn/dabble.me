# frozen_string_literal: true

# What the editor on Write and Edit looks up as it's used (entry_editor.js).
class EntryEditorController < ApplicationController
  before_action :authenticate_user!

  # As far back as the iPhone app's editor looks for tags, and as many as it asks for.
  TAGS_SINCE = 3650.days
  TAGS = 200

  # The writer's hashtags, the one used last first.
  def tags
    counts = Api::HashtagCounts.new(current_user, since: @user_today.to_date - TAGS_SINCE)
    render json: { tags: counts.recent(TAGS).pluck(:tag) }
  end

  # Whether a day already has an entry: what's written for it is then added to that one.
  def day
    render json: { written: current_user.existing_entry(params[:date].to_s).present? }
  end
end
