# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Account security choices", :js, type: :feature do
  let(:user) { create(:user, plan: "PRO Monthly PayHere", email_verified_at: Time.current) }

  before do
    create(:entry, user: user, body: "Pancakes by the river", date: 2.days.ago)
    sign_in user
  end

  describe "browser AI assistants" do
    before do
      @script = page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)["identifier"]
        window.tools = {};
        Object.defineProperty(document, "modelContext", { value: { registerTool: function (tool) { window.tools[tool.name] = tool; } } });
      JS
    end

    after { page.driver.browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: @script) }

    def tools = page.evaluate_script("Object.keys(window.tools)")

    def call_list
      page.evaluate_async_script(<<~JS)
        var done = arguments[0];
        fetch("/webmcp/journal/list", { method: "POST", headers: { "Content-Type": "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content || "" }, body: "{}" })
          .then(function (response) { return response.text(); }).then(done);
      JS
    end

    it "offers journal tools only while they're turned on" do
      visit security_path
      within("#browser-ai") { expect(page).to have_text("Off") }
      expect(tools).to be_empty
      expect(call_list).to include("Journal tools are off")

      within("#browser-ai") { click_button "Turn on" }
      within("#browser-ai") { expect(page).to have_button("Turn off") }
      expect(tools).to include("list_journal_entries", "search_journal_entries")

      result = page.evaluate_async_script("window.tools.list_journal_entries.execute({}).then(arguments[0])")
      expect(result.dig("data", "entries", 0, "excerpt")).to include("Pancakes")
      visit search_path
      expect(page).to have_css('form[toolname="search_journal"]')

      visit security_path
      within("#browser-ai") { click_button "Turn off" }
      within("#browser-ai") { expect(page).to have_button("Turn on") }
      expect(tools).to be_empty
      expect(call_list).to include("Journal tools are off")
    end
  end

  describe "two-factor settings" do
    def code = ROTP::TOTP.new(user.reload.otp_auth_secret).now

    it "turns on, asks for a code on a later visit, and turns off" do
      visit security_path
      click_link "Set Up Two-Factor Authentication"
      expect(page).to have_button("Enable Two-Factor Authentication")
      fill_in "user_token", with: code
      click_button "Enable Two-Factor Authentication"
      expect(page).to have_css("#recovery-codes")

      Capybara.reset_sessions!
      sign_in user.reload
      visit security_path
      click_link "Change Two-Factor Authentication"
      expect(page).to have_text("Confirm it's you")
      fill_in "Code from your authenticator app", with: "000000"
      click_button "Continue..."
      expect(page).to have_text("Sorry, you provided the wrong credentials.")
      fill_in "Code from your authenticator app", with: code
      click_button "Continue..."

      click_button "Trust this browser"
      expect(page).to have_text("Your browser is trusted.")
      click_button "Reset Your Two-factor Authentication"
      expect(page).to have_button("Enable Two-Factor Authentication")
      expect(user.reload).not_to be_otp_enabled
    end
  end
end
