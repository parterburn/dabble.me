# frozen_string_literal: true

# Settings → Entry templates on the web (/settings/templates): the same list the app keeps
# (EntryTemplates, in the account's app settings), the library to add from, and which one the
# email reminder offers to start from. Templates are PRO's: a Free account can look through the
# library here, and any it already has are kept, unseen, for if it goes PRO.
class EntryTemplatesController < ApplicationController
  before_action :authenticate_user!
  helper_method :back_to_write, :write_params
  before_action :require_pro, except: %i[index dismiss_hint]
  before_action :find_template, only: %i[edit update destroy move]

  GONE = "That template is gone."
  TOO_MUCH = "Your templates are too long together to save that. Shorten or delete one first."
  # Far more than a template's 10,000 characters can take as HTML; past it, not parsed.
  MAX_HTML = 200_000

  def index
    @templates = templates
    @library = EntryTemplateLibrary.all
    @reminder_id = current_user.app_settings_hash["reminder_template_id"]
  end

  def new
    @template = { "id" => nil, "name" => "", "runs" => [] }
  end

  def edit; end

  def create
    runs = template_runs
    return too_long({ "id" => nil }, :new) unless runs

    respond_to_change("Template saved.", draft: [{ "id" => nil }, :new], to: back_to_write) do |list|
      next full_alert if list.size >= EntryTemplates::MAX_ADDED

      list << { "id" => EntryTemplates.new_id, "name" => EntryTemplates.clean_name(params[:template_name]),
                "runs" => runs, "library" => nil }
      nil
    end
  end

  def update
    runs = template_runs
    return too_long(@template, :edit) unless runs

    respond_to_change("Template saved.", draft: [@template, :edit]) do |list|
      template = list.find { |item| item["id"] == @template["id"] }
      next GONE unless template

      template["name"] = EntryTemplates.clean_name(params[:template_name])
      template["runs"] = runs
      nil
    end
  end

  def destroy
    respond_to_change("Template deleted.") do |list|
      list.reject! { |item| item["id"] == @template["id"] }
      nil
    end
  end

  # Up or down one place. The first is the one older app builds show.
  def move
    respond_to_change(nil) do |list|
      index = list.index { |item| item["id"] == @template["id"] }
      next GONE unless index

      other = params[:direction] == "up" ? index - 1 : index + 1
      list[index], list[other] = list[other], list[index] if other.between?(0, list.size - 1)
      nil
    end
  end

  def add
    item = EntryTemplateLibrary.find(params[:key])
    return redirect_to(entry_templates_path(write_params), alert: "That template isn't in the library.") unless item

    respond_to_change("#{item.name} added.", to: back_to_write) do |list|
      next full_alert if list.size >= EntryTemplates::MAX_ADDED

      list << { "id" => EntryTemplates.new_id, "name" => item.name, "runs" => item.runs.deep_dup, "library" => item.key }
      nil
    end
  end

  def reminder
    id = params[:reminder_template_id].to_s
    current_user.with_lock do
      settings = current_user.app_settings_hash
      if id.present? && (EntryTemplates.list(settings) || []).any? { |template| template["id"] == id }
        settings["reminder_template_id"] = id
      else
        settings.delete("reminder_template_id")
      end
      current_user.app_settings_hash = settings
      current_user.save!
    end
    redirect_to entry_templates_path, notice: "Reminder email updated."
  end

  # The row on Write that says there are templates (entries/_template_hint), put away for good.
  def dismiss_hint
    current_user.with_lock do
      current_user.app_settings_hash = current_user.app_settings_hash.merge("template_hint_dismissed" => true)
      current_user.save!
    end
    head :no_content
  end

  private

  # From that row, these pages lead back to Write, on the day and with the prompt it had.
  def write_params
    params[:write_day].present? ? { write_day: params[:write_day].to_s, prompt: params[:prompt].to_s.presence }.compact : {}
  end

  def back_to_write
    new_entry_path(day: write_params[:write_day], prompt: write_params[:prompt]) if write_params.any?
  end

  def require_pro
    return if current_user.is_pro?

    redirect_to entry_templates_path, alert: "<a href='#{subscribe_path}' class='alert-link'>Subscribe to PRO</a> to use templates.".html_safe
  end

  def templates
    EntryTemplates.list(current_user.app_settings_hash) || []
  end

  def find_template
    @template = templates.find { |template| template["id"] == params[:id] }
    redirect_to(entry_templates_path, alert: "That template is gone.") unless @template
  end

  def full_alert
    "You can keep up to #{EntryTemplates::MAX_ADDED} templates."
  end

  # The editor's text as runs; nil when it's past the limits (kept as it was, never emptied).
  def template_runs
    html = params[:body].to_s
    return nil if html.length > MAX_HTML

    EntryTemplates.clean_runs(EntryTemplates.from_html(html))
  rescue ArgumentError # (Nokogiri: nested too deep)
    nil
  end

  def too_long(template, page, alert = nil)
    # The form again with what was typed, so nothing written is lost.
    typed = params[:body].to_s.length <= MAX_HTML ? safe_runs(params[:body]) : []
    @template = template.merge("name" => params[:template_name].to_s, "runs" => typed)
    flash.now[:alert] = alert || "That template is too long to save. Keep it under #{EntryTemplates::MAX_CHARACTERS.to_fs(:delimited)} characters."
    render page, status: :unprocessable_content
  end

  def safe_runs(html)
    EntryTemplates.from_html(html)
  rescue ArgumentError
    []
  end

  # Reads, changes and saves the list under the row's lock, as the app's PATCH does, then goes
  # back to the list. The block returns nil, or an alert to show instead of saving (the
  # template went, or the list is full, since the page was loaded). With draft ([template, page]),
  # a list too long together shows the form again with what was typed instead. With to, it goes
  # there once saved, with no notice: Write shows the new template.
  def respond_to_change(notice, draft: nil, to: nil, &)
    alert = change_list(&)
    return too_long(*draft, TOO_MUCH) if draft && alert == TOO_MUCH

    return redirect_to(entry_templates_path(write_params), alert: alert) if alert

    to ? redirect_to(to) : redirect_to(entry_templates_path, notice: notice)
  end

  # The alert, or nil once saved.
  def change_list
    current_user.with_lock do
      settings = current_user.app_settings_hash
      list = (EntryTemplates.list(settings) || []).map(&:dup)
      alert = yield list
      alert ||= TOO_MUCH if EntryTemplates.characters(list) > EntryTemplates::MAX_TOTAL_CHARACTERS
      next alert if alert

      EntryTemplates.store(settings, list)
      current_user.app_settings_hash = settings
      current_user.save!
      nil
    end
  end
end
