# frozen_string_literal: true

# For the editor on Write and Edit (entries/_editor), and a Free account's Write (entries/new_today).
module EntryEditorHelper
  # Under the light bulb. The one Today showed (?prompt=) is first.
  def editor_prompts
    return Inspiration.for_writing(6, first: params[:prompt]).drop(1) if prompt_to_answer

    Inspiration.for_writing(5, first: params[:prompt])
  end

  # The words of the prompt that was tapped on Today (?answer=1), to open Write with it in the entry.
  def prompt_to_answer
    return if params[:answer].blank?

    prompt = Inspiration.writing_prompts.find_by(id: params[:prompt].to_s)
    strip_tags(prompt.body) if prompt
  end

  def editor_templates
    (EntryTemplates.list(current_user.app_settings_hash) || []).select { |template| template["runs"].present? }
  end

  # Whether to say there are templates, to someone with none who hasn't put that away.
  def template_hint?
    settings = current_user.app_settings_hash
    EntryTemplates.list(settings).blank? && !settings["template_hint_dismissed"]
  end

  # "What did I do well today? · Where did I fall short?", under a template's name.
  def template_preview(template)
    template["runs"].pluck("text").join.lines.map(&:strip).compact_blank.join(" · ")
  end

  # [label, command, what's on the button, its keys] for each of the toolbar's groups of formats.
  def editor_formats
    letter = ->(text, style) { tag.span(text, class: "font-reading text-xl #{style}", aria: { hidden: true }) }
    [
      ["Style", [["Bold", "bold", letter.call("B", "font-bold"), "Mod+B"], ["Italic", "italic", letter.call("I", "italic"), "Mod+I"],
                 ["Underline", "underline", letter.call("U", "underline underline-offset-2"), "Mod+U"]]],
      ["Lists", [["Bulleted list", "insertUnorderedList", render("entries/list_icon", numbered: false)],
                 ["Numbered list", "insertOrderedList", render("entries/list_icon", numbered: true)]]]
    ]
  end
end
