require 'rails_helper'

RSpec.describe EntriesHelper, type: :helper do
  describe '#format_body' do
    it 'drops <img> tags so a stored remote image never loads when the entry is viewed' do
      html = helper.format_body('<p>Hi</p><img src="https://tracker.example.com/open.gif"><p>there</p>')

      expect(html).to eq('<p>Hi</p><p>there</p>')
    end

    it 'keeps links and basic formatting' do
      html = helper.format_body('<p><strong>Bold</strong> <a href="https://example.com">link</a></p>')

      expect(html).to include('<strong>Bold</strong>')
      expect(html).to include('href="https://example.com"')
    end
  end

  describe '#day_preview' do
    song = { 'spotify_id' => '4uLU6hMCjMI75M1A2tKUQC', 'title' => 'Heroes', 'artists' => ['David Bowie'] }
    address = 'https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC?si=abc'

    it "is the start of an entry's words, without a song's address" do
      expect(helper.day_preview(Entry.new(body: "<p>Snow &amp; cocoa</p><p>#{address}</p>", songs: [song]))).to eq('Snow & cocoa')
      expect(helper.day_preview(Entry.new(body: "<p>#{'word ' * 100}</p>")).length).to be_between(190, 200)
    end

    it 'names the song, or says there is a photo, where there are no words' do
      expect(helper.day_preview(Entry.new(body: "<p>#{address}</p>", songs: [song]))).to eq('David Bowie - Heroes')
      expect(helper.day_preview(Entry.new(body: '<p>https://open.spotify.com/album/1</p>'))).to eq('https://open.spotify.com/album/1')
      expect(helper.day_preview(Entry.new(body: ''))).to eq('Entry')
      photo = Entry.new(body: '')
      allow(photo).to receive(:image_stored?).and_return(true)
      expect(helper.day_preview(photo)).to eq('Photo')
    end
  end

  describe '#words_to_read' do
    let(:entry) { Entry.new(body: '<p>#Leo ran.</p><p>#family</p>') }

    it "shows a PRO account's #tags as its entries do" do
      allow(helper).to receive(:current_user).and_return(User.new(plan: 'PRO Forever'))
      expect(helper.words_to_read(entry)).to eq('Leo ran. #family')
    end

    it "reads only the HTML an entry is shown with" do
      allow(helper).to receive(:current_user).and_return(User.new(plan: 'PRO Forever'))
      expect(helper.words_to_read(Entry.new(body: '<textarea>#foo bar</textarea>'))).to eq('foo bar')
    end

    it "leaves a Free account's alone" do
      allow(helper).to receive(:current_user).and_return(User.new(plan: 'Free'))
      expect(helper.words_to_read(entry)).to eq('#Leo ran. #family')
    end
  end

  describe '#link_hashtags' do
    def linked(html)
      Capybara.string(helper.link_hashtags(html))
    end

    # The tags it linked, whether or not each is shown with its #.
    def searched(page)
      page.all('a.s-entry-hashtag').map { |link| CGI.unescape(link[:href]).split('=').last }
    end

    it 'links each #tag to a search for it, keeping the text and markup around it' do
      html = helper.link_hashtags('<p><strong>Big day.</strong> #Leo showered and made eggs with #grandma_jo.</p>')

      expect(html).to include('<a href="/search?search%5Bterm%5D=%23Leo" class="s-entry-hashtag">Leo</a> showered')
      expect(html).to include('<a href="/search?search%5Bterm%5D=%23grandma_jo" class="s-entry-hashtag">grandma_jo</a>.</p>')
      expect(html).to start_with('<p><strong>Big day.</strong> ')
      expect(html).to be_html_safe
    end

    it 'finds the same tags as Entry.hashtags_in' do
      body = '<p>#1st time at #2026 #Café #run5k</p>'
      page = linked(body)

      expect(searched(page)).to eq(Entry.hashtags_in(body).map { |tag| "##{tag}" })
      expect(page).to have_link('1st')
      expect(page).not_to have_link('2026')
    end

    it 'finds the same tags as Entry.hashtags_in around URLs' do
      body = '<p>#Leo see https://example.com/notes#today and ' \
             '<a href="https://example.com/notes#later">https://example.com/notes#later</a>, #Run</p>'
      page = linked(body)

      expect(searched(page)).to eq(Entry.hashtags_in(body).map { |tag| "##{tag}" })
      expect(searched(page)).to eq(%w[#Leo #Run])
      expect(page).to have_text('https://example.com/notes#today and')
    end

    it 'links tags in text outside any element, like a plain-text body' do
      body = '#Run this morning<br>then #coffee <a href="/x">#not_a_tag</a>'

      expect(searched(linked(body))).to eq(%w[#Run #coffee])
      expect(Entry.hashtags_in(body)).to eq(%w[Run coffee])
    end

    it 'finds the same tags as Entry.hashtags_in after a stray <' do
      body = '<p>I <note to self #Leo</p>'

      expect(searched(linked(body))).to eq(['#Leo'])
      expect(Entry.hashtags_in(body)).to eq(['Leo'])
    end

    it "leaves text inside an existing link alone" do
      page = linked('<p>See <a href="https://example.com/notes#today">https://example.com/notes#today</a> and #Leo</p>')

      expect(page).to have_link('https://example.com/notes#today', href: 'https://example.com/notes#today')
      expect(searched(page)).to eq(['#Leo'])
    end

    it 'keeps escaped text escaped' do
      html = helper.link_hashtags('<p>&lt;script&gt;alert(1)&lt;/script&gt; #Leo</p>')

      expect(html).to include('&lt;script&gt;alert(1)&lt;/script&gt; <a ')
      expect(html).not_to include('<script>')
    end

    it 'returns HTML without a # unchanged' do
      html = '<p>No tags here.</p>'.html_safe
      expect(helper.link_hashtags(html)).to equal(html)
      expect(helper.link_hashtags(nil)).to be_nil
    end
  end

  describe '#mark_matches' do
    def marked(html, term)
      helper.mark_matches(html.html_safe, Search.new(term: term).pattern)
    end

    it 'marks every match, keeping its case and the markup around it' do
      expect(marked('<p>Snow, then <b>more snow</b>.</p>', 'snow')).to eq('<p><mark>Snow</mark>, then <b>more <mark>snow</mark></b>.</p>')
    end

    it 'marks each of the words in an OR search, and only whole words in a quoted one' do
      expect(marked('<p>coffee and tea</p>', 'coffee OR tea')).to eq('<p><mark>coffee</mark> and <mark>tea</mark></p>')
      expect(marked('<p>The cat concatenates.</p>', '"cat"')).to eq('<p>The <mark>cat</mark> concatenates.</p>')
    end

    it "marks the words of a link, and leaves its address and other tags alone" do
      expect(marked('<p class="snow"><a href="/snow">snow</a></p>', 'snow')).to eq('<p class="snow"><a href="/snow"><mark>snow</mark></a></p>')
    end

    it 'keeps escaped text escaped' do
      html = marked('<p>&lt;script&gt;alert(1)&lt;/script&gt; R&amp;D</p>', '<script>')
      expect(html).to eq('<p><mark>&lt;script&gt;</mark>alert(1)&lt;/script&gt; R&amp;D</p>')
      expect(html).to be_html_safe
    end

    it 'marks a #tag shown without its # when the search has one' do
      tag = '<a class="s-entry-hashtag" href="/search">Leo</a>'
      expect(marked("<p>#{tag} ran</p>", '#leo')).to eq('<p><a class="s-entry-hashtag" href="/search"><mark>Leo</mark></a> ran</p>')
      expect(marked("<p>#{tag} ran</p>", '#le')).to eq('<p><a class="s-entry-hashtag" href="/search"><mark>Le</mark>o</a> ran</p>')
      expect(marked("<p>#{tag} ran</p>", 'eo')).to eq('<p><a class="s-entry-hashtag" href="/search">L<mark>eo</mark></a> ran</p>')
      expect(marked("<p>#{tag} ran</p>", '#')).to eq("<p>#{tag} ran</p>")
    end

    it 'treats what was typed as words, not as a pattern' do
      expect(marked('<p>c++ (code) c</p>', '(code)')).to eq('<p>c++ <mark>(code)</mark> c</p>')
      expect(marked('<p>grew 100%</p>', '.')).to eq('<p>grew 100%</p>')
    end
  end
end
