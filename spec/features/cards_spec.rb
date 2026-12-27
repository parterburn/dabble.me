# frozen_string_literal: true

require "rails_helper"

# The cards signed-in pages are made of (card and even-edges, app.tailwind.css).
RSpec.describe "Cards", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }

  # From a card's edges to the top of the first line's capitals and to its first letter.
  def space_around(first_line)
    page.evaluate_script(<<~JS)
      (function(line) {
        var style = getComputedStyle(line);
        var card = line;
        while (!parseFloat(getComputedStyle(card).borderTopWidth)) { card = card.parentElement; }
        var pen = document.createElement("canvas").getContext("2d");
        pen.font = style.fontWeight + " " + style.fontSize + " " + style.fontFamily;
        var letter = pen.measureText("H");
        var over = (parseFloat(style.lineHeight) - letter.fontBoundingBoxAscent - letter.fontBoundingBoxDescent) / 2;
        var capitals = line.getBoundingClientRect().top + over + letter.fontBoundingBoxAscent - letter.actualBoundingBoxAscent;
        var edges = card.getBoundingClientRect();
        return { top: capitals - edges.top, left: line.getBoundingClientRect().left - edges.left };
      })(document.querySelector(#{first_line.to_json}))
    JS
  end

  it "have as much space over their first line as beside it" do
    today = Time.current.in_time_zone(user.send_timezone).to_date
    FactoryBot.create(:entry, user: user, date: today, body: "<p>Pancakes, then a long walk.</p>")
    sign_in user

    {
      today_path => ["#year-so-far h2 span", ".s-today-entry .s-journal-text p"],
      rewind_path(today.year) => ["#days-written", "#words-written"],
      rewind_path("all") => ["#every-month", "#words-written"],
      edit_user_registration_path => ["#posting-address h2", "#profile h2"],
      new_entry_template_path => ["#entry-template-form label"]
    }.each do |path, lines|
      visit path
      lines.each do |line|
        space = space_around(line)
        expect(space["top"]).to be_within(2.5).of(space["left"]), "#{line}: #{space}"
      end
    end
  end

  it "start today's prompt at the top, level with the button beside it" do
    Inspiration.create!(category: "Question", body: "What made you smile?")
    FactoryBot.create(:entry, user: user, date: 1.week.ago)
    sign_in user
    visit today_path
    expect(page).to have_link("Write Yesterday's Entry") # makes the buttons taller than the words

    space = space_around("h2.trim-top")
    button = page.evaluate_script(<<~JS)
      (function(button) {
        return button.getBoundingClientRect().top - button.closest(".rounded-2xl").getBoundingClientRect().top;
      })(document.querySelector(".button-primary"))
    JS
    expect(space["top"]).to be_within(2.5).of(button)
    expect(space["top"]).to be_within(2.5).of(space["left"])
  end

  it "leave Support, Privacy and Terms under the year beside Today, where there's room" do
    FactoryBot.create(:entry, user: user)
    sign_in user
    visit today_path
    expect(find_by_id("site-links").all("a").map { |link| URI(link["href"]).path }).to eq [support_path, privacy_path, terms_path, "/"]

    page.current_window.resize_to(390, 844)
    expect(page).to have_no_css("#site-links")
  ensure
    page.current_window.resize_to(1400, 1400)
  end
end
