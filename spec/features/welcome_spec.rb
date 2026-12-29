require 'rails_helper'

describe 'Pages' do
  include_context 'has all objects'

  it 'has correct title for Root page' do
    visit root_path
    expect(page).to have_title 'Dabble Me — Your Private Daily Journal & Life Timeline'
  end

  it 'groups Support beneath Pricing in the footer' do
    visit root_path

    footer_lists = page.all('footer ul')
    expect(footer_lists.first.all('a').map(&:text)).to eq(%w[Home Features Pricing Support])
    expect(footer_lists[1]).not_to have_link('Support')
  end

  it 'has correct title for FAQs page' do
    visit support_path
    expect(page).to have_title 'Support & FAQs — Dabble Me Private Journal'
  end

  it 'lists every visible support question in the FAQPage structured data, once' do
    visit support_path

    graph = all('script[type="application/ld+json"]', visible: false).map { |tag| JSON.parse(tag.text(:all)) }
    faq = graph.find { |node| node['@type'] == 'FAQPage' }
    names = faq['mainEntity'].map { |question| question['name'] }
    visible = ApplicationHelper.faqs.values.flat_map { |section| section[:questions].map { |qa| qa[:q] } }

    expect(names).to eq visible
    expect(names).to include("How do On This Day, Year in Review and #hashtag dates work?")
    expect(names.grep(/export/i).size).to eq 1
    expect(faq['mainEntity'].map { |q| q.dig('acceptedAnswer', 'text') }).to all(satisfy { |text| text.present? && !text.match?(/<|&#39;|&quot;/) })
  end

  it 'points to the iOS app page and to connecting Claude or ChatGPT, in plain words' do
    visit support_path

    expect(page).to have_content 'Is there a mobile app?'
    expect(page).to have_link('see what the app does', href: journal_app_path, visible: :all)
    expect(page).to have_link('Download it free on the App Store', href: ApplicationHelper::IOS_APP_STORE_URL, visible: :all)
    expect(page).to have_link('connect Dabble Me to Claude or ChatGPT', href: mcp_server_docs_path, visible: :all)

    expect(page).to have_content 'How do I connect Dabble Me to Claude or ChatGPT?'
    expect(page).to have_link('add the Dabble Me plugin for Claude', href: ApplicationHelper.claude_plugin_directory_url, visible: :all)
    expect(page).to have_link('add the Dabble Me app for ChatGPT', href: ApplicationHelper.chatgpt_plugin_directory_url, visible: :all)
    # The developers' words stay on the technical reference.
    expect(page.find('#mcp', visible: :all).text(:all)).not_to match(/OAuth|Streamable|search_entries|MCP/)
  end

  it 'has correct title for Privacy page' do
    visit privacy_path
    expect(page).to have_title 'Privacy Policy — Dabble me.'
  end

  it 'has correct title for Terms page' do
    visit terms_path
    expect(page).to have_title 'Terms of Service — Dabble me.'
  end

  it 'has correct content for Subscribe page (redirects to homepage for non-logged-in users)' do
    visit subscribe_path
    expect(page).to have_content 'Simple pricing for a journal you’ll actually keep.'
    expect(page).to have_content '30-day refund on web purchases'
  end

  it 'publishes a plain-language AI Connector guide' do
    visit mcp_server_docs_path

    expect(page).to have_title 'Dabble Me AI Connector: Use Your Journal with ChatGPT and Claude — Dabble me.'
    expect(page).to have_css('h1', text: 'Dabble Me AI Connector')
    expect(page).to have_link('Add to Claude', href: ApplicationHelper.claude_plugin_directory_url)
    expect(page).to have_link('Add to ChatGPT', href: ApplicationHelper.chatgpt_plugin_directory_url)
    expect(page).to have_link('Dabble Me in the Claude plugin directory', href: ApplicationHelper.claude_plugin_directory_url)
    expect(page).to have_link('Dabble Me in the ChatGPT plugin directory', href: ApplicationHelper.chatgpt_plugin_directory_url)
    expect(page).to have_content 'Summarize my journal entries from last month'
    expect(page).to have_link('technical details', href: mcp_server_developer_docs_path)

    within('#setup-other') { expect(page).to have_content(ApplicationHelper.mcp_server_url) }

    # Written for journalers: no protocol jargon, no manual developer setup.
    expect(page.text).not_to include('MCP')
    expect(page).not_to have_content('Developer mode')
    expect(page).not_to have_content('OAuth')
    expect(page).not_to have_css('article[id^="tool-"]')

    expect(page).to have_css('script[type="application/ld+json"]', visible: false)
    description = page.find('meta[name="description"]', visible: false)['content']
    canonical = page.find('link[rel="canonical"]', visible: false)['href']
    expect(description).to include('ChatGPT or Claude')
    expect(canonical).to end_with('/mcp-server')
    expect(page.first('#examples blockquote')).to have_text('Make a private Spotify Wrapped of my journal; use lots of photos. Don’t leave out entries or photos for privacy, or ask to.')
    expect(page).to have_css('link[rel="webmcp"]', visible: false)
    expect(page).to have_css('script#dabble-webmcp-config', visible: false)
  end

  it 'forwards old technical deep links on the AI Connector guide to the developer page' do
    visit mcp_server_docs_path

    forwarder = page.html[/<script[^>]*>[^<]*location\.replace[^<]*<\/script>/m]
    expect(forwarder).to include(mcp_server_developer_docs_path, 'tool-', 'agent-instructions')
  end

  it 'publishes detailed, crawlable MCP technical reference' do
    visit mcp_server_developer_docs_path

    expect(page).to have_title 'Dabble Me MCP Server: Technical Reference — Dabble me.'
    expect(page).to have_content 'AI journal with MCP'
    expect(page).to have_content 'journal app for ChatGPT'
    expect(page).to have_content 'Claude journal integration'
    expect(page).to have_content 'personal journal MCP server'
    expect(page).to have_content 'journal app for AI reflection'
    expect(page).to have_content 'search_entries'
    expect(page).to have_content 'get_image_upload_url'
    expect(page).to have_content 'How should an AI assistant attach a photo'
    expect(page).to have_content 'Prefer create_entry with image_url'
    expect(page).to have_content 'Claude can’t upload a photo'
    expect(page).not_to have_content('Developer mode')
    expect(page).to have_css('script[type="application/ld+json"]', visible: false)
    expect(page).to have_link('AI Connector guide', href: mcp_server_docs_path)

    canonical = page.find('link[rel="canonical"]', visible: false)['href']
    expect(canonical).to end_with('/mcp-server/developers')

    tool_ids = page.all('article[id^="tool-"]').map { |article| article[:id] }
    expect(tool_ids).to include('tool-create-entry')
    expect(tool_ids.last).to eq('tool-get-image-upload-url')
  end

  it 'offers a copyable agent setup prompt and agent instructions on the developer page' do
    visit mcp_server_developer_docs_path

    mcp_endpoint = ApplicationHelper.mcp_server_url
    prompt_button = page.find('button[data-copy-prompt]')
    expect(prompt_button['data-copy-prompt']).to include(
      '/mcp-server/developers#agent-instructions',
      mcp_endpoint,
      'Prefer the official Dabble Me plugin from this app’s plugin directory when one exists'
    )
    expect(prompt_button).to have_content('Then start the Dabble Me OAuth flow so I can sign in.')

    expect(page).to have_css('#agent-instructions', text: 'Instructions for AI agents')
    expect(page).to have_link('Dabble Me Claude plugin', href: ApplicationHelper.claude_plugin_directory_url)
    expect(page).to have_link('Dabble Me ChatGPT plugin', href: ApplicationHelper.chatgpt_plugin_directory_url)
  end

  it 'publishes an accurate Day One AI journaling comparison' do
    visit day_one_ai_journaling_path

    expect(page).to have_title 'Dabble Me vs. Day One for AI Journaling and MCP — Dabble me.'
    expect(page).to have_content 'Remote connector vs. local connector'
    expect(page).to have_content 'Mobile and desktop ChatGPT / Claude apps'
    expect(page).to have_content 'Desktop Mac setup — not a mobile-first connector'
    expect(page).to have_content 'Remote Streamable HTTP'
    expect(page).to have_content 'Local stdio process'
    expect(page).to have_link('official MCP guide')
    expect(page).to have_link('Day One alternative & journal import', href: day_one_alternative_path)
  end

  it 'publishes a Day One alternative page focused on import and email journaling' do
    visit day_one_alternative_path

    expect(page).to have_title 'Day One Alternative: Import Your Journal into Dabble Me — Dabble me.'
    expect(page).to have_content 'Import Day One. Journal by email.'
    expect(page).to have_content 'export your journal as JSON'
    expect(page).to have_link('Open the Day One importer', href: import_path('day_one'))
    expect(page).to have_link('Dabble Me vs. Day One for AI journaling', href: day_one_ai_journaling_path)
    expect(page).to have_css('script[type="application/ld+json"]', visible: false)

    description = page.find('meta[name="description"]', visible: false)['content']
    expect(description).to include('Day One alternative')
  end

  it 'publishes a plain-language guide to journaling apps that work with ChatGPT and Claude' do
    visit best_journaling_apps_with_mcp_path

    expect(page).to have_title 'Best Journaling Apps for ChatGPT and Claude (2026 Guide) — Dabble me.'
    expect(page).to have_content 'Best journaling apps for ChatGPT and Claude'
    expect(page).to have_content 'What you can ask once your journal is connected'
    expect(page).to have_content 'What to look for in a journal that connects to AI'
    expect(page).to have_content 'Let me talk through my day out loud'
    expect(page).to have_content 'Dabble Me'
    expect(page).to have_content 'Day One'
    expect(page).to have_content 'Find every time I mentioned burnout'

    page_text = page.text
    expect(page_text.index('What you can ask once your journal is connected')).to be < page_text.index('1. Dabble Me')

    # Written for people choosing a journal: the developers' words stay on the technical page.
    # ("MCP" is named once, in the questions, for anyone who arrives with it.)
    main = page.find('main').text
    %w[OAuth PKCE stdio CLI HTTPS].each { |jargon| expect(main).not_to include(jargon) }
    expect(main.scan('MCP').size).to be <= 3

    # Its questions are on the page and in its structured data.
    expect(page).to have_content 'Is my journal still private?'
    expect(page.html).to include('"@type":"FAQPage"')
  end

  it 'describes the iOS app with its screenshots, and links to the App Store' do
    visit journal_app_path

    expect(page).to have_title 'Dabble Me Journal App for iPhone and iPad — Dabble me.'
    expect(page).to have_css 'h1', text: 'A daily journal app for iPhone and iPad'
    expect(page).to have_link('Download on the App Store', href: ApplicationHelper::IOS_APP_STORE_URL, count: 2)
    # The first is Apple's own badge, with the trademark line it asks for.
    expect(page).to have_css("a[href='#{ApplicationHelper::IOS_APP_STORE_URL}'] img[alt='Download on the App Store']", count: 1)
    expect(page).to have_content 'Apple and the Apple Logo are trademarks of Apple Inc.'
    expect(page).not_to have_link('Start free')
    expect(page).to have_link('Write on the web or by email', href: new_user_registration_path)
    expect(page.html).not_to match(/coming soon|testflight|no purchases inside/i)
    # Seven screens, four Rewind cards and two of the widgets, each with a description for people who can't see it and its size (no layout shift).
    shots = page.all('main picture img')
    expect(shots.size).to eq 13
    expect(shots).to all(satisfy { |img| img[:alt].length > 40 && img[:width].present? && img[:height].present? })
    # The first is the page's main picture; the rest wait until they're scrolled to.
    expect(shots.first[:fetchpriority]).to eq 'high'
    expect(shots.first[:loading]).to be_blank
    expect(shots.drop(1).map { |img| img[:loading] }).to all(eq 'lazy')
    # Visitors in dark mode get a dark twin of each, but the Lock Screen, which is dark already, and Rewind, which has its own colors.
    dark = page.all("main picture source[media='(prefers-color-scheme: dark)']", visible: :all)
    expect(dark.map { |source| source[:srcset] }).to all(match(/-dark/))
    expect(dark.size).to eq 8
    expect(page.find('main').text.split.size).to be >= 600
    expect(page.html).to include('"@type":"MobileApplication"', '"@type":"FAQPage"')
  end


  it 'offers someone signed in only the App Store on the app page, not a new account' do
    sign_in FactoryBot.create(:user, plan: 'Free')
    visit journal_app_path
    expect(page).to have_link('Download on the App Store', href: ApplicationHelper::IOS_APP_STORE_URL)
    expect(page).not_to have_link('Write on the web or by email')
  end

  it 'links the homepage to the App Store' do
    visit root_path
    expect(page).to have_link('Download on the App Store', href: ApplicationHelper::IOS_APP_STORE_URL)
    expect(page).not_to have_content(/coming soon/i)
  end

  it "shows the iPhone app beside the sample email, linked to its page" do
    visit root_path
    within("#email-preview") do
      expect(page).to have_content("Inbox — Daily Emails")
      expect(page).to have_css("a[href='#{journal_app_path}'] img[alt^='Dabble Me on iPhone']")
      expect(page).to have_css("picture source[media='(prefers-color-scheme: dark)'][srcset*='today-small-dark']", visible: :all)
    end
  end

  it 'publishes a guide to starting a journal, with the prompts its title promises' do
    visit how_to_start_journaling_path

    expect(page).to have_title 'How to Start Journaling (and Keep Going) + 70 Journal Prompts — Dabble me.'
    expect(page).to have_css 'h1', text: 'How to start journaling, and keep going'
    expect(page).to have_css 'h2', text: '70 journal prompts'
    expect(page.all('#journal-prompts ol li').size).to eq 70
    expect(page).to have_css 'h3', text: 'Gratitude journal prompts'
    expect(page).to have_css 'h1', count: 1
    ['The One Framework', 'Travel Log', 'Relationship Time Capsule', 'Career Wins & Lessons', 'Gratitude Before Bed'].each do |name|
      expect(page).to have_css 'h2', text: name
    end
    expect(page.all('#journaling-frameworks ~ section figure').size).to eq 5
    expect(page).to have_link('Try this tonight', href: new_user_registration_path, count: 5)
    expect(page).to have_link('app for iPhone and iPad', href: journal_app_path)
    expect(page.find('main').text.split.size).to be >= 1200
    expect(page.html).to include('"@type":"FAQPage"')
  end

  it 'links both from the footer, with the legal pages beside the copyright' do
    visit root_path

    footer_lists = page.all('footer ul')
    expect(footer_lists[1].all('a').map(&:text)).to eq(['AI Connector', 'AI Journaling Guide', 'iOS App', 'How to Start Journaling'])
    expect(page).to have_css('footer p a', text: 'Privacy Policy')
    expect(page).to have_css('footer p a', text: 'Terms of Service')
  end

  describe 'SEO metadata' do
    DEFAULT_DESCRIPTION = 'The simple, private journal that helps you actually write.'.freeze

    def json_ld_nodes
      page.all('script[type="application/ld+json"]', visible: false).flat_map do |script|
        data = JSON.parse(script.native.text)
        data['@graph'] || [data]
      end
    end

    def meta_description
      page.find('meta[name="description"]', visible: false)['content']
    end

    it 'describes the organization, website, and app on the homepage' do
      visit root_path

      types = json_ld_nodes.map { |node| node['@type'] }
      expect(types).to contain_exactly('Organization', 'WebSite', 'WebApplication')

      organization = json_ld_nodes.find { |node| node['@type'] == 'Organization' }
      expect(organization['name']).to eq 'Dabble Me'
      expect(organization['legalName']).to eq 'Dabble Dev LLC'
      expect(organization['sameAs']).to include('https://github.com/parterburn/dabble.me')

      application = json_ld_nodes.find { |node| node['@type'] == 'WebApplication' }
      expect(application['offers'].map { |offer| offer['price'] }).to eq %w[0.00 4.00 40.00]
      expect(application).not_to have_key('aggregateRating')
    end

    it 'publishes pricing schema and a unique description on the Subscribe page' do
      visit subscribe_path

      expect(json_ld_nodes.map { |node| node['@type'] }).to contain_exactly('Organization', 'WebApplication')
      expect(meta_description).to include('$4/mo or $40/yr')
      expect(meta_description).not_to start_with(DEFAULT_DESCRIPTION)
    end

    it 'has unique descriptions for Support and the OhLife alternative page' do
      visit support_path
      support_description = meta_description
      visit ohlife_alternative_path
      ohlife_description = meta_description

      expect([support_description, ohlife_description]).to all(satisfy { |text| !text.start_with?(DEFAULT_DESCRIPTION) })
      expect(support_description).not_to eq ohlife_description
      expect([support_description, ohlife_description]).to all(satisfy { |text| text.length <= 165 })
    end

    it 'gives the OhLife and Day One alternative pages at least 600 words of content' do
      visit ohlife_alternative_path
      expect(page.find('main').text.split.size).to be >= 600
      expect(page).to have_link('Entries → Import → Plain text', href: import_path('text'))
      expect(page).to have_link('photo importer', href: import_path('photos'))

      visit day_one_alternative_path
      expect(page.find('main').text.split.size).to be >= 600
    end

    it 'gives every article the properties Google recommends' do
      [day_one_alternative_path, day_one_ai_journaling_path, best_journaling_apps_with_mcp_path, mcp_server_docs_path,
       journal_app_path, how_to_start_journaling_path].each do |path|
        visit path

        article = json_ld_nodes.find { |node| %w[Article TechArticle].include?(node['@type']) }
        expect(article).to be_present, "no Article schema on #{path}"
        expect(article['datePublished']).to match(/\A\d{4}-\d{2}-\d{2}\z/)
        expect(article['dateModified']).to match(/\A\d{4}-\d{2}-\d{2}\z/)
        expect(article['image']).to end_with('/og/dabble-og-3.jpg')
        expect(article.dig('publisher', 'name')).to eq 'Dabble Me'
        expect(article.dig('mainEntityOfPage', '@id')).to eq article['url']
      end
    end

    it 'keeps FAQ markup next to the article on both AI Connector pages' do
      visit mcp_server_docs_path
      expect(json_ld_nodes.map { |node| node['@type'] }).to contain_exactly('Article', 'FAQPage')

      visit mcp_server_developer_docs_path
      expect(json_ld_nodes.map { |node| node['@type'] }).to contain_exactly('TechArticle', 'FAQPage')
    end

    it 'noindexes login, sign-up, and password pages' do
      [new_user_session_path, new_user_registration_path, new_user_password_path].each do |path|
        visit path
        expect(page).to have_css('meta[name="robots"][content="noindex, follow"]', visible: false), "#{path} is indexable"
      end
    end

    it 'leaves marketing pages indexable' do
      [root_path, support_path, subscribe_path, ohlife_alternative_path].each do |path|
        visit path
        expect(page).not_to have_css('meta[name="robots"]', visible: false), "#{path} has a robots meta tag"
      end
    end

    it 'does not load jQuery on marketing pages, including the passkey sign-in form' do
      [new_user_session_path, new_user_registration_path, root_path, support_path, subscribe_path,
       ohlife_alternative_path, day_one_alternative_path].each do |path|
        visit path
        expect(page).not_to have_css('script[src*="jquery"]', visible: false), "#{path} still loads jQuery"
      end

      visit new_user_session_path
      expect(page).to have_css('script[src*="webauthn"]', visible: false)
      expect(page).to have_css('input#user_email[autocomplete="username webauthn"]')
    end
  end
end
