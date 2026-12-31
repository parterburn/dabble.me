# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Reflecting on an entry", type: :feature, js: true do
  include_context "has all objects"
  include_context "reflections configured"

  let!(:ai_entry) { FactoryBot.create(:entry, user: paid_user_ai, date: Date.new(2026, 6, 10), body: "<p>Long walk by the river.</p>") }

  before do
    stub_claude("Sounds restful.\n\n**What did you notice?**")
    sign_in paid_user_ai
  end

  def open_reflection
    visit day_entry_path(year: 2026, month: 6, day: 10)
    find("button[aria-label='Actions for June 10, 2026']").click
    expect(all("[id^=entry-menu] li").map(&:text)).to eq(["Reflect on Entry", "Edit Entry", "Delete Entry"])
    click_button "Reflect on Entry"
  end

  it "explains the feature and sends nothing to Anthropic until Agree & Generate Reflection is pressed" do
    open_reflection

    within("dialog.s-reflection-dialog[open]") do
      expect(page).to have_content("sends this entry to Anthropic")
      expect(page).to have_button("Agree & Generate Reflection")
      expect(page).to have_no_css(".s-reflection-note")
      find(".close").click
    end

    expect(page).to have_no_css("dialog.s-reflection-dialog[open]")
    expect(a_request(:post, ReflectionHelpers::CLAUDE_MESSAGES_URL)).not_to have_been_made
  end

  it "keeps the title and the X in place while a long one scrolls" do
    open_reflection
    moved = page.evaluate_script(<<~JS)
      (function(dialog) {
        dialog.querySelector(".s-reflection-body").innerHTML = "<p>A long day.</p>".repeat(100);
        var close = dialog.querySelector(".close"), from = close.getBoundingClientRect().top;
        dialog.scrollTop = 500;
        return [dialog.scrollTop, close.getBoundingClientRect().top - from];
      })(document.querySelector("dialog.s-reflection-dialog[open]"))
    JS
    expect(moved).to eq([500, 0])
  end

  it "shows the reflection in a dialog and saves nothing" do
    open_reflection

    within("dialog.s-reflection-dialog[open]") do
      expect(page).to have_css(".s-reflection-date", text: /Wednesday, Jun 10, 2026/i) # uppercased by CSS
      click_button "Agree & Generate Reflection"
      expect(page).to have_css("strong", text: "What did you notice?")
      expect(page).to have_css(".s-reflection-note", text: "Written by AI from this entry")
      find(".close").click
    end

    expect(page).to have_no_css("dialog.s-reflection-dialog[open]")
    expect(ai_entry.reload.body).to eq("<p>Long walk by the river.</p>")
  end

  it "asks for the agreement once, then starts right away" do
    open_reflection
    click_button "Agree & Generate Reflection"
    expect(page).to have_css(".s-reflection-body strong", text: "What did you notice?")

    # A fresh page, so the answer comes from the account.
    open_reflection
    expect(page).to have_css(".s-reflection-body strong", text: "What did you notice?")
    expect(page).to have_no_button("Agree & Generate Reflection")
    expect(a_request(:post, ReflectionHelpers::CLAUDE_MESSAGES_URL)).to have_been_made.twice
  end

  it "shows the same reflection when it's opened again on the same page" do
    open_reflection
    click_button "Agree & Generate Reflection"
    expect(page).to have_css(".s-reflection-body strong", text: "What did you notice?")
    find("dialog.s-reflection-dialog .close").click

    find("button[aria-label='Actions for June 10, 2026']").click
    click_button "Reflect on Entry"
    expect(page).to have_css(".s-reflection-body strong", text: "What did you notice?")
    expect(a_request(:post, ReflectionHelpers::CLAUDE_MESSAGES_URL)).to have_been_made.once
  end

  it "asks again when they closed it without agreeing" do
    open_reflection
    find("dialog.s-reflection-dialog .close").click
    open_reflection
    expect(page).to have_button("Agree & Generate Reflection")
  end

  it "puts a crisis line over the reflection when the entry suggests one, and again when it's reopened" do
    ai_entry.update!(body: "<p>I don't want to be here anymore.</p>")
    open_reflection
    expect(page).to have_no_css(".s-crisis-support")
    click_button "Agree & Generate Reflection"
    expect(page).to have_css(".s-crisis-support", text: "If you or someone you know is having a difficult time, free support is available.")
    find("dialog.s-reflection-dialog .close").click

    find("button[aria-label='Actions for June 10, 2026']").click
    click_button "Reflect on Entry"
    expect(page).to have_css(".s-crisis-support")
    expect(page).to have_css(".s-reflection-body strong", text: "What did you notice?")
  end
end
