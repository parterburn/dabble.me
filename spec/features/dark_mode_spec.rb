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

  it "shows an entry as on a light device when its colors can't be overruled" do
    entry.update!(body: '<blockquote style="color: black !important; background-color: rgba(0, 0, 0, 0)">On nothing</blockquote>' \
                        '<div style="background: #1a1a1a"><span style="color: white !important">On black</span></div>' \
                        '<p>In ink, with <a href="https://example.com" style="text-decoration: none !important">a link</a></p>')
    emulate(scheme: "dark")
    visit day_entry_path(year: 2026, month: 3, day: entry.date.day)

    expect(page).to have_content("In ink")
    expect(style("body", "backgroundColor")).to eq("rgb(22, 23, 20)")
    expect(style(".s-journal-text", "backgroundColor")).to eq("rgb(249, 247, 243)")
    expect(style(".s-journal-text blockquote", "color")).to eq("rgb(0, 0, 0)")
    expect(style(".s-journal-text div[style]", "backgroundColor")).to eq("rgb(26, 26, 26)")
    expect(style(".s-journal-text span", "color")).to eq("rgb(255, 255, 255)")
    expect(style(".s-journal-text p", "color")).to eq("rgb(12, 12, 9)")
    expect(style(".s-journal-text a", "color")).to eq("rgb(92, 102, 84)")
  end

  it "is darkest behind entries, with the side menu and the badges a step lighter" do
    entry
    emulate(scheme: "dark")
    visit entries_path

    expect(page).to have_css(".s-journal-days")
    [".site-header", ".s-journal-panes", ".s-journal-days"].each { |part| expect(style(part, "backgroundColor")).to eq("rgb(22, 23, 20)") }
    [".s-side-nav", ".s-journal-days li a > span"].each { |part| expect(style(part, "backgroundColor")).to eq("rgb(31, 32, 28)") }

    emulate(scheme: "light")
    expect(style(".s-journal-panes", "backgroundColor")).to eq("rgb(255, 255, 255)")
    expect(style(".s-side-nav", "backgroundColor")).to eq("rgb(249, 247, 243)")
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
