# frozen_string_literal: true

module Api
  module V1
    # GET/PATCH /api/v1/app_settings: the iOS app's settings that belong to the account, not the
    # phone, so they come back after signing out or reinstalling and follow the writer to a new
    # phone. Only what was ever set is stored; anything never set is null, so the app can tell
    # "never chosen" (keep this phone's own, and send it up) from "chosen, and empty".
    #
    # - entry_templates: the writer's templates, in order, each {id, name, runs, library}
    #   (EntryTemplates); runs are the template as typed ({text, bold, italic, underline})
    # - entry_template: the first template's runs, for builds that know only one template;
    #   such a build saving it changes the first template
    # - reminder_template_id: the template the email reminder offers to start from ("" for none)
    # - entry_template_auto: whether every new entry starts with it
    # - widget_content: what the medium Home Screen widget shows next to today's date (Settings →
    #   Home Screen Widget). Each widget's own choice (Edit Widget) stays on the phone.
    class AppSettingsController < BaseController
      WIDGET_CONTENTS = %w[prompt promptEntry memoryCount memoryEntry].freeze

      def show
        render json: settings_json(current_user)
      end

      # PATCH { entry_template: [...], entry_template_auto: true, widget_content: "prompt" } (any of them)
      def update
        user = current_user
        # Read, change and save under the row's lock: two phones each sending one setting at once
        # would otherwise each save the whole JSON and lose the other's.
        user.with_lock { apply_update(user) }
      end

      private

      def apply_update(user)
        settings = user.app_settings_hash

        error = apply_templates(settings) || apply_reminder_template(settings)
        return render_error(:unprocessable_content, 'invalid', error) if error

        settings['entry_template_auto'] = boolean(:entry_template_auto) if provided?(:entry_template_auto)
        if provided?(:widget_content)
          content = params[:widget_content].to_s
          return render_error(:unprocessable_content, 'invalid', 'Unknown widget choice.') unless WIDGET_CONTENTS.include?(content)

          settings['widget_content'] = content
        end

        user.app_settings_hash = settings
        if user.save
          render json: settings_json(user)
        else
          render_error(:unprocessable_content, 'invalid', 'Could not save your settings.', details: user.errors.full_messages)
        end
      end

      # The templates, or (a build that knows only one) the first template. An error, or nil.
      def apply_templates(settings)
        if provided?(:entry_templates)
          templates = EntryTemplates.clean_list(params[:entry_templates])
          return 'Those templates could not be saved.' if templates.nil?

          EntryTemplates.store(settings, templates)
        elsif provided?(:entry_template)
          runs = EntryTemplates.clean_runs(params[:entry_template])
          return 'That template could not be saved.' if runs.nil?

          EntryTemplates.store_single(settings, runs)
        end
        nil
      end

      # The template the reminder emails offer: one of the account's, or "" for none.
      def apply_reminder_template(settings)
        return unless provided?(:reminder_template_id)

        id = params[:reminder_template_id].to_s
        return settings.delete('reminder_template_id') && nil if id.empty?
        return 'Unknown template.' unless EntryTemplates.list(settings)&.any? { |template| template['id'] == id }

        settings['reminder_template_id'] = id
        nil
      end

      def settings_json(user)
        settings = user.app_settings_hash
        {
          entry_template: settings['entry_template'],
          entry_templates: EntryTemplates.list(settings),
          reminder_template_id: settings['reminder_template_id'],
          entry_template_auto: settings['entry_template_auto'],
          widget_content: settings['widget_content']
        }
      end

      # JSON null is "not in this request". The iOS client encodes an unset optional as null,
      # and an emptied template as []. Treating null as a value would clear the template, turn
      # the switch off, or reject the save (a null widget choice is not one of the four).
      def provided?(key)
        params.key?(key) && !params[key].nil?
      end

      def boolean(key)
        ActiveModel::Type::Boolean.new.cast(params[key]) ? true : false
      end
    end
  end
end
