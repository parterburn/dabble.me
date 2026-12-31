module CrisisSupportHelper
  # Over a Reflection (reflection.js) when the entry suggests its writer may be in danger.
  # `helpline`: nil where we don't know one. The iPhone app's is CrisisSupportCard: change the
  # words in both.
  #
  # Built here, not in a partial: Rails, Sentry and New Relic note each partial they render, by
  # name, and nothing may record that someone was shown this.
  def crisis_support_card(helpline)
    support = helpline && !helpline.free ? "support" : "free support"

    tag.section(class: "s-crisis-support", aria: { labelledby: "crisis-support-title" }) do
      safe_join([
        tag.h5("If you or someone you know is having a difficult time, #{support} is available.", id: "crisis-support-title"),
        tag.p(helpline&.how || "Many countries have a helpline you can call, text or chat with."),
        tag.div(safe_join(crisis_support_ways(helpline)), class: "s-crisis-support__ways"),
        *crisis_support_small_print(helpline).map { |words| tag.p(words, class: "s-crisis-support__more") }
      ])
    end
  end

  private

  OUTSIDE = { target: "_blank", rel: "noopener noreferrer" }.freeze
  private_constant :OUTSIDE

  def crisis_support_small_print(helpline)
    record = "We keep no record of showing you this."
    return ["In immediate danger, call your local emergency number.", "Support comes from independent helplines, not Dabble Me. #{record}"] unless helpline

    directory = link_to("Find a helpline in your country", CrisisSupport::DIRECTORY, **OUTSIDE)
    [
      safe_join(["In immediate danger, call #{helpline.emergency}. #{helpline.elsewhere} ", directory, "."]),
      "Support comes from #{helpline.name}, not Dabble Me. #{record}"
    ]
  end

  def crisis_support_ways(helpline)
    return [link_to("Find a Helpline", CrisisSupport::DIRECTORY, class: "btn btn-primary", **OUTSIDE)] unless helpline

    [
      link_to("Call #{helpline.call}", "tel:#{helpline.call.delete(' ')}", class: "btn btn-primary s-crisis-support__phone"),
      (link_to("Text #{helpline.text}", "sms:#{helpline.text.delete(' ')}", class: "btn btn-default s-crisis-support__phone") if helpline.text),
      (link_to("Chat Online", helpline.chat, class: "btn btn-default", **OUTSIDE) if helpline.chat)
    ].compact
  end
end
