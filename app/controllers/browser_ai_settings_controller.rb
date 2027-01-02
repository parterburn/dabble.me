# frozen_string_literal: true

# Account security → Connected apps: whether an AI assistant in the writer's browser may use the
# journal tools (Webmcp::JournalController). Off until they turn it on here.
class BrowserAiSettingsController < ApplicationController
  before_action :authenticate_user!

  def create
    current_user.allow_browser_ai!(true)
    redirect_to security_path(anchor: "connected-apps"), notice: "Browser AI assistants can now read your journal."
  end

  def destroy
    current_user.allow_browser_ai!(false)
    redirect_to security_path(anchor: "connected-apps"), notice: "Browser AI assistants are turned off."
  end
end
