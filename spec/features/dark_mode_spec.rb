# frozen_string_literal: true

require "rails_helper"

# The signed-in site is dark when the device is (colors.scss).
RSpec.describe "Dark mode", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:entry) do
    FactoryBot.create(:entry, user: user, date: Date.new(2026, 3, 4),
                              body: '<p><span style="color: rgb(0, 0, 0); background-color: white">Pasted</span> by the lake</p>')
  end

  def emulate(media: "", scheme: "")
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", media: media, features: [{ name: "prefers-color-scheme", value: scheme }])
  end

  def style(selector, property)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json}))[#{property.to_json}]")
  end

  before { sign_in user }

  after { emulate }

  it "is dark when the device is, down to colors that came with an entry's words" do
    emulate(scheme: "dark")
    visit day_entry_path(year: 2026, month: 3, day: entry.date.day)

    expect(page).to have_content("Pasted by the lake")
    expect(style("body", "backgroundColor")).to eq("rgb(22, 23, 20)")
    expect(style(".s-journal-text p", "color")).to eq("rgb(244, 243, 238)")
    expect(style(".s-journal-text span", "color")).to eq("rgb(244, 243, 238)")
    expect(style(".s-journal-text span", "backgroundColor")).to eq("rgba(0, 0, 0, 0)")
  end

  it "keeps words readable whose colors can't be overruled" do
    entry.update!(body: '<div style="background: white !important; color: black">On white</div><p style="margin: 0 !important">In ink</p>' \
                        '<blockquote style="color: black !important; background-color: transparent">On nothing</blockquote>' \
                        '<em style="color: black !important; background: none">On none</em>')
    emulate(scheme: "dark")
    visit day_entry_path(year: 2026, month: 3, day: entry.date.day)

    expect(page).to have_content("In ink")
    expect(style(".s-journal-text div[style]", "backgroundColor")).to eq("rgb(255, 255, 255)")
    expect(style(".s-journal-text div[style]", "color")).to eq("rgb(0, 0, 0)")
    expect(style(".s-journal-text p[style]", "backgroundColor")).to eq("rgb(249, 247, 243)")
    expect(style(".s-journal-text p[style]", "color")).to eq("rgb(12, 12, 9)")
    expect(style(".s-journal-text blockquote[style]", "backgroundColor")).to eq("rgb(249, 247, 243)")
    expect(style(".s-journal-text em[style]", "backgroundColor")).to eq("rgb(249, 247, 243)")
  end

  it "stays light on paper, and on a light device" do
    emulate(media: "print", scheme: "dark")
    visit day_entry_path(year: 2026, month: 3, day: entry.date.day)
    expect(style(":root", "colorScheme")).to eq("light dark")
    expect(page.evaluate_script("getComputedStyle(document.documentElement).getPropertyValue('--surface')")).to eq("#fff")

    emulate(scheme: "light")
    expect(style("body", "backgroundColor")).to eq("rgb(249, 247, 243)")
    expect(style(".s-journal-text span", "backgroundColor")).to eq("rgb(255, 255, 255)")
  end
end
