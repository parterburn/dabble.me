require 'rails_helper'

describe 'Search' do
  include_context 'has all objects'

  it 'shows matching entries, with export under them and the AI connector after that' do
    paid_entry.update!(body: 'Katelyn got so drunk she does not remember a thing.')
    sign_in paid_user
    visit search_path(search: { term: 'a thing' })

    expect(page).to have_content('remember a thing')
    expect(page).to have_css('#search-export a', text: 'Export This Entry')
    expect(page).to have_css("summary", text: "Chat with your journal")
  end

  it "unfolds how to connect an AI app", js: true do
    sign_in paid_user
    visit search_path
    expect(page).to have_no_link("Add to Claude")

    find("summary", text: "Chat with your journal").click
    expect(page).to have_link("Add to Claude", href: ApplicationHelper.claude_plugin_directory_url)
    expect(page).to have_link("Add to ChatGPT", href: ApplicationHelper.chatgpt_plugin_directory_url)
    expect(page).to have_css("code", text: ApplicationHelper.mcp_server_url)
    expect(page).to have_button("Copy connector address")
    expect(page).to have_no_text("needs Dabble Me PRO")
  end

  it "has a Go button once there's something to look for, over the Journal too", js: true do
    paid_entry.update!(body: "<p>Then a rainbow.</p>")
    sign_in paid_user

    [entries_path, search_path].each do |path|
      visit path
      expect(page).to have_no_button("Go")
      fill_in "Search your entries", with: "rainbow"
      click_button "Go"
      expect(page).to have_current_path(search_path(search: { term: "rainbow" }))
      expect(page).to have_css("article mark", text: "rainbow")
    end
  end

  it "leaves Go to the keyboard on phones", js: true do
    paid_entry.update!(body: "<p>Then a rainbow.</p>")
    sign_in paid_user
    page.current_window.resize_to(390, 844)

    visit search_path
    fill_in "Search your entries", with: "rainbow"
    expect(page).to have_no_button("Go")
    find_field("Search your entries").send_keys(:enter)
    expect(page).to have_css("article mark", text: "rainbow")
    expect(page).to have_no_button("Go")
  ensure
    page.current_window.resize_to(1400, 1400)
  end

  it "has the same green border in use, over a shadow", js: true do
    sign_in paid_user
    visit entries_path
    box = find("search form")
    border = box.style("border-top-width", "border-top-color")
    expect(box).to match_style("border-top-width" => "2px", "box-shadow" => "none")

    find_field("Search your entries").click
    expect(box).to match_style("box-shadow" => /px/)
    expect(box).to match_style(border)
  end

  it "shows an entry in full on a phone when its match is past where it would be cut", js: true do
    paid_entry.update!(body: "<p>Rain first.</p>#{'<p>A line in the middle.</p>' * 12}<p>Then a rainbow.</p>")
    sign_in paid_user
    page.current_window.resize_to(390, 844)

    visit search_path(search: { term: "rainbow" })
    expect(page).to have_css("article mark", text: "rainbow")
    expect(page).to have_no_button("Show more")

    visit search_path(search: { term: "rain first" })
    expect(page).to have_css("article mark", text: "Rain first")
    expect(page).to have_button("Show more")
  ensure
    page.current_window.resize_to(1400, 1400)
  end
end
