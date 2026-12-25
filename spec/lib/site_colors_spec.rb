# frozen_string_literal: true

require "rails_helper"

# The signed-in site's colors, light and dark (colors.scss, and app.tailwind.css for the restyled pages).
RSpec.describe "The site's colors" do
  def colors(css)
    css.scan(/--([\w-]+):\s*([^;]+);/).to_h
  end

  def luminance(hex)
    hex = hex.delete("#")
    hex = hex.gsub(/./) { |digit| digit * 2 } if hex.length == 3
    channels = hex.scan(/../).map do |pair|
      value = pair.hex / 255.0
      value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055)**2.4
    end
    channels.zip([0.2126, 0.7152, 0.0722]).sum { |channel, weight| channel * weight }
  end

  def contrast(one, other)
    lighter, darker = [luminance(one), luminance(other)].minmax.reverse
    (lighter + 0.05) / (darker + 0.05)
  end

  def dark_colors(css)
    colors(css[/@media screen and \(prefers-color-scheme: dark\) \{\s*:root \{.*?\}/m])
  end

  let(:list) { Rails.root.join("app/assets/stylesheets/colors.scss").read }
  let(:light) { colors(list[/^:root \{.*?\}/m]) }
  let(:dark) { dark_colors(list) }

  it "has a dark color for each light one" do
    expect(dark.keys).to match_array(light.keys)
  end

  it "has a dark color for each olive and cream on the restyled pages" do
    css = Rails.root.join("app/frontend/stylesheets/app.tailwind.css").read
    steps = colors(css[/@theme \{.*?\n\}/m]).keys.grep(/\Acolor-(olive|cream)-/)

    expect(steps).to be_present
    expect(dark_colors(css).keys).to include(*steps)
  end

  it "can be read, light and dark" do
    [light, dark].each do |set|
      text = %w[ink ink-soft muted accent accent-strong].product(%w[page surface raised])
      pairs = text + [%w[accent accent-tint], %w[accent lifted], %w[ink lifted], %w[ink mark], %w[on-accent accent], %w[on-accent accent-strong],
                      %w[success success-tint], %w[danger surface], %w[danger danger-tint], %w[notice notice-tint], %w[warning warning-tint]]
      too_faint = pairs.reject { |words, behind| contrast(set.fetch(words), set.fetch(behind)) >= 4.5 }

      expect(too_faint).to be_empty
      expect(contrast(set.fetch("field-border"), set.fetch("surface"))).to be >= 3
    end
  end
end
