# frozen_string_literal: true

# Settings → Entry templates on the web (/settings/templates): the same list the app keeps
# (EntryTemplates, in the account's app settings), the library to add from, and which one the
# email reminder offers to start from.
class EntryTemplatesController < ApplicationController
  before_action :authenticate_user!
  before_action :find_template, only: %i[edit update destroy move]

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
    return redirect_to(entry_templates_path, alert: "You can keep up to #{EntryTemplates::MAX_TEMPLATES} templates.") if full?

    runs = template_runs
    return too_long({ "id" => nil }, :new) unless runs

    change do |list|
      list << { "id" => EntryTemplates.new_id, "name" => EntryTemplates.clean_name(params[:template_name]),
                "runs" => runs, "library" => nil }
    end
    redirect_to entry_templates_path, notice: "Template saved."
  end

  def update
    runs = template_runs
    return too_long(@template, :edit) unless runs

    change do |list|
      template = list.find { |item| item["id"] == @template["id"] }
      template["name"] = EntryTemplates.clean_name(params[:template_name])
      template["runs"] = runs
    end
    redirect_to entry_templates_path, notice: "Template saved."
  end

  def destroy
    change { |list| list.reject! { |item| item["id"] == @template["id"] } }
    redirect_to entry_templates_path, notice: "Template deleted."
  end

  # Up or down one place. The first is the one older app builds show.
  def move
    change do |list|
      index = list.index { |item| item["id"] == @template["id"] }
      other = params[:direction] == "up" ? index - 1 : index + 1
      list[index], list[other] = list[other], list[index] if other.between?(0, list.size - 1)
    end
    redirect_to entry_templates_path
  end

  def add
    item = EntryTemplateLibrary.find(params[:key])
    return redirect_to(entry_templates_path, alert: "That template isn't in the library.") unless item
    return redirect_to(entry_templates_path, alert: "You can keep up to #{EntryTemplates::MAX_TEMPLATES} templates.") if full?

    change do |list|
      list << { "id" => EntryTemplates.new_id, "name" => item.name, "runs" => item.runs, "library" => item.key }
    end
    redirect_to entry_templates_path, notice: "#{item.name} added."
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

  private

  def templates
    EntryTemplates.list(current_user.app_settings_hash) || []
  end

  def find_template
    @template = templates.find { |template| template["id"] == params[:id] }
    redirect_to(entry_templates_path, alert: "That template is gone.") unless @template
  end

  def full?
    templates.size >= EntryTemplates::MAX_TEMPLATES
  end

  # The editor's text as runs; nil when it's past the limits (kept as it was, never emptied).
  def template_runs
    EntryTemplates.clean_runs(EntryTemplates.from_html(params[:body]))
  end

  def too_long(template, page)
    # The form again with what was typed, so nothing written is lost.
    @template = template.merge("name" => params[:template_name].to_s, "runs" => EntryTemplates.from_html(params[:body]))
    flash.now[:alert] = "That template is too long to save. Keep it under #{EntryTemplates::MAX_CHARACTERS.to_fs(:delimited)} characters."
    render page, status: :unprocessable_content
  end

  # Read, change and save the list under the row's lock, as the app's PATCH does.
  def change
    current_user.with_lock do
      settings = current_user.app_settings_hash
      list = (EntryTemplates.list(settings) || []).map(&:dup)
      yield list
      EntryTemplates.store(settings, list.first(EntryTemplates::MAX_TEMPLATES))
      current_user.app_settings_hash = settings
      current_user.save!
    end
  end
end
