module CrisisSupportHelper
  # Over a Reflection (reflection.js) when the entry suggests its writer may be in danger.
  # `helpline`: nil where we don't know one. The iPhone app's is CrisisSupportCard: change the
  # words in both.
  #
  # Built here, not in a partial: Rails, Sentry and New Relic note each partial they render, by
  # name, and nothing may record that someone was shown this.
  def crisis_support_card(helpline)
    outside = { target: "_blank", rel: "noopener noreferrer" }
    offer = helpline&.line || "Free, confidential helplines are there to listen in many countries."
    danger = "If you're in immediate danger, call #{helpline&.emergency || 'your local emergency number'}."
    elsewhere = [" #{helpline.elsewhere} ", link_to("Find a helpline in your country", CrisisSupport::DIRECTORY, **outside), "."] if helpline

    tag.section(class: "s-crisis-support", aria: { labelledby: "crisis-support-title" }) do
      safe_join([
        tag.h5("You can talk to someone right now", id: "crisis-support-title"),
        tag.p("If you're thinking about suicide or hurting yourself, you don't have to handle it alone. #{offer}"),
        tag.div(safe_join(crisis_support_ways(helpline, outside)), class: "s-crisis-support__ways"),
        tag.p(safe_join([danger, *elsewhere]), class: "s-crisis-support__more"),
        tag.p("Dabble Me keeps no record of showing you this.", class: "s-crisis-support__more")
      ])
    end
  end

  private

  def crisis_support_ways(helpline, outside)
    return [link_to("Find a Helpline", CrisisSupport::DIRECTORY, class: "btn btn-primary", **outside)] unless helpline

    [
      link_to("Call #{helpline.call}", "tel:#{helpline.call.delete(' ')}", class: "btn btn-primary s-crisis-support__phone"),
      (link_to("Text #{helpline.text}", "sms:#{helpline.text.delete(' ')}", class: "btn btn-default s-crisis-support__phone") if helpline.text),
      (link_to("Chat Online", helpline.chat, class: "btn btn-default", **outside) if helpline.chat)
    ].compact
  end
end
