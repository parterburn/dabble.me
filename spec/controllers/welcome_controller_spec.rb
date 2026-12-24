require 'rails_helper'

RSpec.describe WelcomeController, type: :controller do
  include_context 'has all objects'

  describe 'index' do
    it 'should show the welcome page to non-logged in users' do
      get :index
      expect(response.status).to eq 200
      expect(response.body).to have_content("Your life, written down and remembered.")
    end

    it 'calls past entries Rewind, with the Slab backward icon and a sample heading like the real email' do
      get :index

      expect(response.body).to have_css('h3', text: 'On This Day & Year in Review')
      expect(response.body).to have_css('.slab-icon.slab-icon--backward', count: 2)
      expect(response.body).to have_content('Rewind years back')
      expect(response.body).not_to match(/blasts? from the past|Remember this\?/i)
      # The sample entry is picked at random: 6 months back or this day years ago.
      expect(response.body).to match(/(Rewind 6 months|On this day (3|10) years ago) • \w{3}, \w{3} \d{1,2}, \d{4} you wrote\.\.\./)
    end

    it 'should redirect to latest entry for logged in users' do
      entry
      not_my_entry
      sign_in user
      get :index
      expect(response.status).to eq 302
      expect(response).to redirect_to(today_url)
    end
  end

  describe 'subscribe' do
    it 'keeps yearly stats apart from the Year in Review' do
      get :subscribe

      expect(response.body).to have_css('h3', text: 'Yearly stats & Spotify')
      stats_card = Capybara.string(response.body).find('h3', text: 'Yearly stats & Spotify').find(:xpath, '..')
      expect(stats_card).not_to have_content(/Year in Review/i)
    end

    it 'puts the Paul Graham quote between the prices and what PRO adds' do
      get :subscribe

      expect(response.body.scan('worth so much more than that').size).to eq 1
      expect(response.body).to match(%r{/year.*worth so much more than that.*What you unlock with PRO}m)
    end
  end

  describe 'mcp_server' do
    it 'renders the plain-language AI Connector guide' do
      get :mcp_server

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(
        '<title>Dabble Me AI Connector: Use Your Journal with ChatGPT and Claude — Dabble me.</title>'
      )
    end
  end

  describe 'mcp_server_developers' do
    it 'renders documentation from the MCP tool schemas' do
      get :mcp_server_developers

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('<title>Dabble Me MCP Server: Technical Reference — Dabble me.</title>')
      expect(response.body).to have_content('search_entries')
      expect(response.body).to have_content('query (required)')
    end
  end
end
