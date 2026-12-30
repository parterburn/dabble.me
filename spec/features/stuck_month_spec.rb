# frozen_string_literal: true

require "rails_helper"

# The line under a month's name, only while it's stuck to the top (.s-stuck-line).
RSpec.describe "A month stuck to the top on a computer", :js, type: :feature do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }

  before do
    [Date.new(2026, 2, 10), Date.new(2026, 3, 10)].each do |day|
      FactoryBot.create(:entry, user: user, date: day, body: "<p>A long day.</p>" * 60)
    end
    sign_in user
  end

  after { page.current_window.resize_to(1400, 1400) }

  # Where the first line that shows is, from the bottom of the name over it. nil if none does.
  def line_under(name, line)
    page.evaluate_script(<<~JS, name, line)
      (function(name, line) {
        var names = Array.from(document.querySelectorAll(name));
        var shown = Array.from(document.querySelectorAll(line)).find(function(line) {
          var box = line.getBoundingClientRect();
          return document.elementFromPoint(box.left + box.width / 2, box.top + 0.5) === line;
        });
        if (!shown) return null;
        var top = shown.getBoundingClientRect().top;
        return Math.min.apply(null, names.map(function(name) { return Math.abs(top - name.getBoundingClientRect().bottom); }));
      })(arguments[0], arguments[1])
    JS
  end

  def scroll(selector, top)
    page.evaluate_script("document.querySelector(arguments[0]).scrollTo({ top: arguments[1], behavior: 'instant' })", selector, top)
  end

  it "has a line under it in Search and in a narrow Journal" do
    page.current_window.resize_to(1000, 700)
    [entries_path, search_path(search: { term: "long" })].each do |path|
      visit path
      expect(page).to have_css(".s-journal-month", count: 2)
      expect(line_under(".s-journal-month", ".s-stuck-line")).to be_nil
      scroll("html", 600)
      expect(line_under(".s-journal-month", ".s-stuck-line")).to be_within(0.5).of(0)
    end
  end

  it "has a line under it in the list of days beside the Journal" do
    days = Date.new(2026, 3, 11)..Date.new(2026, 3, 30)
    days.each { |day| FactoryBot.create(:entry, user: user, date: day, body: "<p>A day.</p>") }
    page.current_window.resize_to(1280, 700)
    visit entries_path
    expect(page).to have_css("aside h2", text: "March 2026")
    expect(line_under("aside h2", "aside > .border-t")).to be_nil
    scroll("aside", 300)
    expect(line_under("aside h2", "aside > .border-t")).to be_within(0.5).of(0)
  end
end
