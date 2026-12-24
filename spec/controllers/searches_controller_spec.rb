require 'rails_helper'

RSpec.describe SearchesController, type: :controller do
  include_context 'has all objects'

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
      expect(response.body).to have_content("Use hashtags in your entries and they'll be listed here.")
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
      expect(response.body).to have_content("Tip: Use")
      expect(response.body).to have_content("hashtags throughout your entries and you'll see a tag cloud appear here")
    end

    it 'shows matching entries, export, and an AI connector CTA for a paid user' do
      sign_in paid_user
      paid_entry.update!(body: 'Katelyn got so drunk she does not remember a thing.')

      get :show, params: { search: { term: 'a thing' } }

      expect(response.status).to eq 200
      expect(response.body).to have_content('remember a thing')
      expect(response.body).to have_content('Export Search Entries')
      expect(response.body).to have_link('How to use the AI Connector', href: mcp_server_docs_path)
      expect(response.body).not_to have_selector('code', text: 'AI connector')
      expect(response.body).not_to have_css('.email-address-box')
      expect(response.body).not_to have_css('.email-post-card a', text: 'Export Search Entries')
    end
  end
end
