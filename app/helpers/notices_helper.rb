# What a page says about what was just done (shared/_notice_pill and shared/_notice_card).
module NoticesHelper
  PILL_LENGTH = 40 # about what fits across a phone

  # Whether a notice is short enough to read in the few seconds the pill stays. One with a link or
  # other markup, or more than a sentence, waits in a card until it's dismissed.
  def brief_notice?(text)
    text.present? && text.length <= PILL_LENGTH && !text.match?(/[<>&]|[.!?]\s/)
  end
end
