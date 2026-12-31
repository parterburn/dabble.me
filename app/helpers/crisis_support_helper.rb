module CrisisSupportHelper
  # Over a Reflection (reflection.js) when the entry suggests its writer may be in danger.
  # `helpline`: nil where we don't know one. The iPhone app's is CrisisSupportCard: change the
  # words in both.
  #
  # Built here, not in a partial: Rails, Sentry and New Relic note each partial they render, by
  # name, and nothing may record that someone was shown this.
  def crisis_support_card(helpline)
    outside = { target: "_blank", rel: "noopener noreferrer" }
    support = helpline && !helpline.free ? "support" : "free support"
    from = "Support comes from #{helpline&.name || 'independent helplines'}, not Dabble Me."
    danger = "In immediate danger, call #{helpline&.emergency || 'your local emergency number'}."
    elsewhere = [" #{helpline.elsewhere} ", link_to("Find a helpline in your country", CrisisSupport::DIRECTORY, **outside), "."] if helpline

    tag.section(class: "s-crisis-support", aria: { labelledby: "crisis-support-title" }) do
      safe_join([
        tag.h5("If you or someone you know is having a difficult time, #{support} is available.", id: "crisis-support-title"),
        tag.p(helpline&.how || "Many countries have a helpline you can call, text or chat with."),
        tag.div(safe_join(crisis_support_ways(helpline, outside)), class: "s-crisis-support__ways"),
        tag.p(safe_join([danger, *elsewhere]), class: "s-crisis-support__more"),
        tag.p("#{from} We keep no record of showing you this.", class: "s-crisis-support__more")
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
