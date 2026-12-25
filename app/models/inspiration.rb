class Inspiration < ActiveRecord::Base
  IMPORT_CATEGORIES = ["OhLife", "Ahhlife", "Email", "Seed", "Trailmix", "Day One", "Apple Journal", "Plain text", "JSON", "Diarium", "750 Words"].freeze

  has_many :entries
  scope :without_imports_or_email, -> { where("category NOT IN (?)", IMPORT_CATEGORIES) }
  scope :without_imports_or_email_or_tips, -> { without_imports_or_email.where("category != 'Tip'") }
  scope :writing_prompts, -> { where(category: "Question") }

  validates :category, presence: true
  validates :body, presence: true

  def inspired_by
    if IMPORT_CATEGORIES.include?(category)
      "Source: #{category}"
    elsif category == "Tip"
      "Tip"
    else
      "Inspiration: #{category}"
    end
  end

  def was_changed?(params)
    true if params[:inspiration][:category] != self.category || params[:inspiration][:body] != self.body
  end

  # A few questions to answer on the Write pages, from the ones the iPhone app picks from. The
  # one with the id first, that Today showed, leads.
  def self.for_writing(count, first: nil)
    shown = writing_prompts.find_by(id: first.to_s) if first.present?
    others = writing_prompts.where.not(id: shown&.id).order(Arel.sql("RANDOM()"))
    [shown, *others.limit(shown ? count - 1 : count)].compact
  end

  # The same question all day, on Today here and in the iPhone app.
  def self.for_day(date)
    count = writing_prompts.count
    writing_prompts.order(:id).offset(date.yday % count).first if count.positive?
  end

  def self.random
    return nil unless (count = without_imports_or_email.count) > 0

    without_imports_or_email.offset(rand(count)).first
  end
end
