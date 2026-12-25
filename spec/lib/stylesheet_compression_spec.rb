# frozen_string_literal: true

require "rails_helper"

# A deploy runs the built stylesheet through Sass a second time, to make it smaller, and there Sass
# takes CSS's own round() or min() for its functions of the same name. That fails the deploy, and
# neither the tests nor a development server do it.
RSpec.describe "Compressing the stylesheet, as a deploy does" do
  it "leaves CSS that Sass can read again" do
    css = Rails.application.assets["application.css"].to_s

    expect(SassC::Engine.new(css, style: :compressed).render).to include(".contribution-graph")
  end
end
