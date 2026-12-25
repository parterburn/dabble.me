# frozen_string_literal: true

require "rails_helper"

RSpec.describe "The logo in the signed-in header", type: :feature, js: true do
  include_context "has all objects"

  let(:logo) { find(".site-header__wordmark") }

  def style(selector, property)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json}))[#{property.to_json}]")
  end

  def boxes
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll(".site-header__wordmark, .site-nav__item, .site-header__write")).map(function(element) {
        var box = element.getBoundingClientRect();
        return [box.left, box.top, box.width, box.height];
      })
    JS
  end

  before do
    sign_in paid_user
    visit entries_path
    find("h1").hover
  end

  it "ends in an olive dot" do
    expect(logo.text).to eq("Dabble me.")
    expect(style(".site-header__dot", "color")).to eq("rgb(92, 102, 84)")
    expect(style(".site-header__wordmark", "color")).to eq("rgb(12, 12, 9)")
  end

  it "shows a blinking cursor under the mouse, moving and recoloring nothing" do
    expect(page).to have_no_css(".site-header__cursor")
    before = boxes

    logo.hover

    expect(page).to have_css(".site-header__cursor", text: "|", visible: :all)
    expect(style(".site-header__cursor", "visibility")).to eq("visible")
    expect(style(".site-header__cursor", "animationName")).to eq("wordmark-cursor")
    expect(style(".site-header__wordmark", "color")).to eq("rgb(12, 12, 9)")
    expect(boxes).to eq(before)

    find("h1").hover
    expect(page).to have_no_css(".site-header__cursor")
  end

  it "leaves the cursor still for people who ask for less motion" do
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [{ name: "prefers-reduced-motion", value: "reduce" }])
    logo.hover

    expect(style(".site-header__cursor", "visibility")).to eq("visible")
    expect(style(".site-header__cursor", "animationName")).to eq("none")
  ensure
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end

  it "keeps the ring around it for the keyboard" do
    find("body").send_keys(:tab) until page.evaluate_script("document.activeElement.className") == "site-header__wordmark"

    expect(style(".site-header__wordmark", "outlineStyle")).to eq("solid")
    expect(style(".site-header__wordmark", "outlineColor")).to eq("rgb(92, 102, 84)")
  end
end
