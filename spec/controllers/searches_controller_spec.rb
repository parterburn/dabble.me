require 'rails_helper'

RSpec.describe SearchesController, type: :controller do
  include_context 'has all objects'

  def text
    Nokogiri::HTML(response.body).at_css('.tw').text.squish
  end

  # Initiate objects
  before :each do
    user
    entry
  end

  describe 'show' do
    it 'should redirect to login url if not logged in' do
      get :show
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    it 'should not allow search for a free user' do
      sign_in user
      get :show
      expect(response.status).to eq 200
      expect(response.body).to have_link('See PRO plans', href: subscribe_path)
      expect(response.body).to have_content('PRO searches every word and #hashtag in your journal. $4 a month or $40 a year.')
      expect(text).to include("Use #hashtags in your entries and they'll be listed here. With PRO, click one")
    end

    it "tells a free user how many entries match, without showing them" do
      entry.update!(body: "First snow of the year, and a sled.")
      sign_in user
      get :show, params: { search: { term: "snow" } }
      expect(response.body).to have_css(".s-pro-card h2", text: "1 entry mentions “snow”")
      expect(response.body).to have_link("See PRO plans", href: subscribe_path)
      expect(response.body).not_to include("and a sled")

      get :show, params: { search: { term: "volcano" } }
      expect(response.body).to have_css(".s-pro-card h2", text: "Nothing mentions “volcano” yet")
    end

    it "escapes the search words in the PRO card" do
      sign_in user
      get :show, params: { search: { term: "<img src=x>" } }
      expect(Nokogiri::HTML(response.body).css(".s-pro-card img")).to be_empty
    end

    it 'should allow search for a paid user' do
      sign_in user
      user.plan = 'PRO Gumroad Monthly'
      user.save
      get :show
      expect(response.status).to eq 200
      expect(text).to include("Use #hashtags in your entries and they'll be listed here. Click one")
    end

    it 'shows matching entries, export, and an AI connector CTA for a paid user' do
      sign_in paid_user
      paid_entry.update!(body: 'Katelyn got so drunk she does not remember a thing.')

      get :show, params: { search: { term: 'a thing' } }

      expect(response.status).to eq 200
      expect(response.body).to have_content('remember a thing')
      expect(response.body).to have_css('mark', text: 'a thing', count: 2) # in the count and in the entry
      expect(response.body).to have_link('Export This Entry', href: export_entries_path(search: { term: 'a thing' }))
      expect(response.body).to have_link("More about the Dabble Me connector", href: mcp_server_docs_path, visible: :all)
    end

    it 'lists the tags in use, the one used last first' do
      sign_in paid_user
      { 1 => '#Leo at the park', 2 => '#hiking with #Leo', 3 => '#hiking' , 4 => '#hiking' }.each do |days, body|
        FactoryBot.create(:entry, user: paid_user, date: Date.current - days, body: body)
      end
      get :show
      tags = Nokogiri::HTML(response.body).css('section[aria-labelledby=your-tags] li').map { |tag| tag.text.squish }

      expect(tags).to eq(['#Leo 2 entries', '#hiking 3 entries'])
    end

    it "shows six tags, with the rest behind a link" do
      FactoryBot.create(:entry, user: paid_user, date: 1.day.ago, body: ("a".."l").map { |letter| "#tag#{letter}" }.join(" "))
      sign_in paid_user
      get :show

      section = Nokogiri::HTML(response.body).at_css("section[aria-labelledby=your-tags]")
      expect(section.css("li").size).to eq 12
      expect(section.css("details li").size).to eq 6
      expect(section.at_css("summary").text).to eq "Show 6 more tags"
    end

    it 'lists results a page at a time' do
      sign_in paid_user
      3.times { |n| FactoryBot.create(:entry, user: paid_user, date: Date.new(2026, 3, 1 + n), body: "Snow, day #{n + 1}") }
      get :show, params: { search: { term: 'snow' }, per: 2, page: 2 }

      expect(text).to include('3 entries mention snow')
      expect(response.body).to have_link('Export These 3 Entries')
      expect(response.body).to have_css('article', count: 1, text: 'Snow, day 1')
    end
  end
end
