require 'rails_helper'

RSpec.describe Newsletter do
  before { stub_const('Newsletter::ROOT', Rails.root.join('spec/fixtures/newsletters')) }

  let(:newsletter) { Newsletter.find('sample') }
  let(:pro) { FactoryBot.create(:user, plan: 'PRO Monthly PayHere', first_name: 'Ann') }

  around do |example|
    with_env('GIFT_CODES' => 'pals:3months:300', 'NEWSLETTER_GIFT_CODE' => 'pals') { example.run }
  end

  def write_entries(user, count, year: 2026)
    count.times { |day| FactoryBot.create(:entry, user: user, body: 'text', date: Time.utc(year, 3, day + 1, 12)) }
  end

  it 'refuses names that are not plain folder names' do
    expect { Newsletter.find('../config') }.to raise_error(Newsletter::Error)
    expect { Newsletter.find('missing') }.to raise_error(Newsletter::Error, /No newsletter/)
  end

  it 'gives each person the first letter they qualify for, counting only that year' do
    write_entries(pro, 2)
    quiet = FactoryBot.create(:user, plan: 'PRO Yearly PayHere')
    write_entries(quiet, 1)
    write_entries(quiet, 4, year: 2025)

    expect(newsletter.variant_for(pro)).to eq('active')
    expect(newsletter.variant_for(quiet)).to eq('quiet')
  end

  it 'goes to PRO accounts that still take updates' do
    opted_out = FactoryBot.create(:user, plan: 'PRO Monthly PayHere', send_updates: false)
    deleted = FactoryBot.create(:user, plan: 'PRO Monthly PayHere', deleted_at: Time.current)
    no_prompts = FactoryBot.create(:user, plan: 'PRO Forever', frequency: [])

    expect(newsletter.audience('pro')).to contain_exactly(pro, no_prompts)
    expect(newsletter.recipient?(opted_out)).to be(false)
    expect(newsletter.recipient?(deleted)).to be(false)
  end

  it 'goes to free accounts that were active lately and never bounced' do
    signed_in = FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 2.months.ago)
    wrote = FactoryBot.create(:user, plan: nil)
    FactoryBot.create(:entry, user: wrote, body: 'text', date: 3.months.ago)
    FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 3.years.ago)
    FactoryBot.create(:user, plan: 'Free')
    FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 1.month.ago, emails_bounced: 2)
    FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 1.month.ago, send_updates: false)

    expect(newsletter.audience('free')).to contain_exactly(signed_in, wrote)
    expect(newsletter.variant_for(signed_in)).to eq('free')
    expect(newsletter.recipient?(signed_in)).to be(true)
    expect(newsletter.recipient?(pro)).to be(true)
  end

  it 'can take in quiet free accounts that have written a few entries' do
    directory = Pathname(Dir.mktmpdir).join('wide')
    FileUtils.cp_r(Rails.root.join('spec/fixtures/newsletters/sample'), directory)
    config = YAML.safe_load_file(directory.join('newsletter.yml'))
    config['audiences']['free']['or_entries_at_least'] = 5
    directory.join('newsletter.yml').write(config.to_yaml)
    wide = described_class.new('wide', directory)

    writer = FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 6.years.ago)
    5.times { |n| FactoryBot.create(:entry, user: writer, body: 'text', date: 6.years.ago + n.days, created_at: 6.years.ago) }
    dabbler = FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 6.years.ago)
    4.times { |n| FactoryBot.create(:entry, user: dabbler, body: 'text', date: 6.years.ago + n.days, created_at: 6.years.ago) }
    bounced = FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 6.years.ago, emails_bounced: 1)
    5.times { |n| FactoryBot.create(:entry, user: bounced, body: 'text', date: 6.years.ago + n.days, created_at: 6.years.ago) }
    recent = FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 1.month.ago)

    expect(wide.audience('free')).to contain_exactly(writer, recent)
    expect(newsletter.audience('free')).to contain_exactly(recent)
  end

  it 'refuses a newsletter whose variants leave someone without a letter' do
    directory = Pathname(Dir.mktmpdir)
    directory.join('letter.md').write("---\nsubject: Hi\n---\n\nBody\n")
    directory.join('newsletter.yml').write({ 'year' => 2026, 'audiences' => { 'pro' => {}, 'free' => {} },
                                             'variants' => [{ 'name' => 'only', 'plan' => 'pro' }] }.to_yaml)

    expect { described_class.new('broken', directory) }.to raise_error(Newsletter::Error, /free needs a variant/)
  end

  describe Newsletter::Letter do
    it 'fills placeholders, keeps only the blocks for the variant, and renders HTML and plain text' do
      write_entries(pro, 3)
      rendered = newsletter.letter.render(newsletter.values_for(pro), variant: 'active')

      expect(rendered.subject).to eq('Your 2026 in 3 entries')
      expect(rendered.preview).to eq('A look back.')
      expect(rendered.html).to include('Hi Ann,', '<a href="https://test/rewind/2026">your rewind</a>', 'Here is what is new.', '<h2>Thanks</h2>', '<li>one</li>')
      expect(rendered.html).not_to include('when you like', '{{')
      expect(rendered.text).to include('See your rewind (https://test/rewind/2026).', "Thanks\n", '- one')
      expect(rendered.text).not_to include('**', '##')
    end

    it 'gives the other variant its own subject and blocks, with no gap where one was dropped' do
      rendered = newsletter.letter.render(newsletter.values_for(pro), variant: 'quiet')

      expect(rendered.subject).to eq('What is new')
      expect(rendered.markdown).to start_with("Hi Ann,\n\nHere is what is new.\n\n[Write](https://test/write) when you like.\n\n## Thanks")
      expect(rendered.html).not_to include('your rewind')
    end

    it 'greets someone with no first name' do
      nameless = FactoryBot.create(:user, plan: 'PRO Monthly PayHere', first_name: nil)
      expect(newsletter.letter.render(newsletter.values_for(nameless), variant: 'quiet').html).to include('Hi there,')
    end

    it 'fails on a placeholder nothing fills' do
      expect { newsletter.letter.render({ 'first_name' => 'Ann' }, variant: 'active') }.to raise_error(Newsletter::Error, /nothing fills/)
    end

    def letter_from(text)
      path = Pathname(Dir.mktmpdir).join('letter.md')
      path.write(text)
      described_class.new(path, %w[active quiet])
    end

    it 'refuses a block that names no variant, or is left open' do
      expect { letter_from("---\nsubject: Hi\n---\n\n{{#actve}}\nx\n{{/actve}}\n") }.to raise_error(Newsletter::Error, /names no variant/)
      expect { letter_from("---\nsubject: Hi\n---\n\n{{#active}}\nx\n") }.to raise_error(Newsletter::Error, /no matching line/)
    end

    it 'refuses a subject that misses a variant' do
      expect { letter_from("---\nsubject:\n  active: Hi\n---\n\nBody\n") }.to raise_error(Newsletter::Error, /every variant/)
    end
  end

  describe Newsletter::Send do
    let(:send) { Newsletter::Send.new(newsletter) }
    let!(:active) { pro.tap { |user| write_entries(user, 2) } }
    let!(:quiet) { FactoryBot.create(:user, plan: 'PRO Yearly PayHere') }
    let!(:free) { FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 1.week.ago) }
    let!(:lapsed) { FactoryBot.create(:user, plan: 'Free', last_sign_in_at: 4.years.ago) }

    around do |example|
      with_env('MAILING_ADDRESS' => '1 Main St, Denver, CO') { example.run }
    end

    it 'plans who gets which letter and skips people already sent' do
      expect(send.plan).to eq('active' => [active.id], 'quiet' => [quiet.id], 'free' => [free.id])

      NewsletterDelivery.create!(user: active, newsletter: 'sample', variant: 'active', created_at: Time.current)
      again = Newsletter::Send.new(newsletter)
      expect(again.plan).to eq('active' => [], 'quiet' => [quiet.id], 'free' => [free.id])
      expect(again.already_delivered).to eq(1)
    end

    it 'can be limited to one plan and to a number of emails' do
      expect(Newsletter::Send.new(newsletter, plan: 'free').plan).to eq('free' => [free.id])
      expect(Newsletter::Send.new(newsletter, plan: 'pro').queue).to eq([active.id, quiet.id])
      expect(Newsletter::Send.new(newsletter, limit: 2).queue).to eq([active.id, quiet.id])
    end

    it 'starts with the most recently active people' do
      never = FactoryBot.create(:user, plan: 'PRO Forever')
      signed_in = FactoryBot.create(:user, plan: 'PRO Forever', last_sign_in_at: 2.days.ago)
      wrote = FactoryBot.create(:user, plan: 'PRO Forever', last_sign_in_at: 3.years.ago)
      FactoryBot.create(:entry, user: wrote, body: 'text', date: Time.utc(2025, 3, 1, 12), created_at: 1.day.ago)

      expect(send.plan['quiet']).to eq([wrote.id, signed_in.id, quiet.id, never.id])
      expect(Newsletter::Send.new(newsletter, plan: 'pro', limit: 2).queue).to eq([active.id, wrote.id])
    end

    it 'queues one spaced-out job per person' do
      queued = []
      allow(NewsletterDeliveryJob).to receive(:set) do |wait:|
        double(perform_later: nil).tap { |job| allow(job).to receive(:perform_later) { |*args| queued << [wait, *args] } }
      end

      expect(send.deliver!(per_minute: 60)).to eq(3)
      expect(queued).to eq([[0.seconds, active.id, 'sample'], [1.second, quiet.id, 'sample'], [2.seconds, free.id, 'sample']])
    end

    it 'will not send without a postal address' do
      with_env('MAILING_ADDRESS' => nil) do
        expect(send.blockers).to include(/MAILING_ADDRESS/)
        expect { send.deliver!(per_minute: 60) }.to raise_error(Newsletter::Error)
      end
    end
  end

  describe 'a letter with a gift link' do
    let(:rewind) do
      stub_const('Newsletter::ROOT', Rails.root.join('newsletters'))
      described_class.find('2026-rewind')
    end

    def blockers
      with_env('MAILING_ADDRESS' => '1 Main St, Denver, CO') { Newsletter::Send.new(rewind).blockers }
    end

    it 'is ready with a capped code that has places left' do
      expect(blockers).to be_empty
    end

    it 'is held back without a listed code, without a cap, or once it is used up' do
      with_env('NEWSLETTER_GIFT_CODE' => nil) { expect(blockers).to include(/not a code in GIFT_CODES/) }
      with_env('GIFT_CODES' => 'pals:3months') { expect(blockers).to include(/no cap/) }
      with_env('GIFT_CODES' => 'pals:3months:1') do
        GiftRedemption.create!(user: pro, code: 'pals', expires_at: 1.month.from_now)
        expect(blockers).to include(/used up/)
        # Letters already queued still go out.
        expect(rewind.values_for(pro)).to include('gift_url' => 'https://test/gift/pals')
      end
    end

    it 'fails rather than go out with no link' do
      with_env('NEWSLETTER_GIFT_CODE' => nil) do
        expect { rewind.letter.render(rewind.values_for(pro), variant: 'rewind') }.to raise_error(Newsletter::Error, /nothing fills/)
      end
    end

    it 'has no gift code written in the letter, because the repository is public' do
      expect(Rails.root.join('newsletters/2026-rewind/letter.md').read).not_to match(%r{/gift/\w})
    end
  end

  it 'writes the 2026 Rewind with the entry count for writers and without the Rewind for everyone else' do
    stub_const('Newsletter::ROOT', Rails.root.join('newsletters'))
    rewind = described_class.find('2026-rewind')
    write_entries(pro, 20)
    opening = 'Dabble Me turned twelve, and it changed more this past year than the previous decade combined. ' \
              'I initially built it for myself, and I keep building the things that keep me journaling.'

    writer = rewind.letter.render(rewind.values_for(pro), variant: rewind.variant_for(pro))
    expect(writer.subject).to eq("What's New & Your 2026 Rewind")
    expect(writer.text).to include('You wrote 20 entries in 2026, and your Rewind is ready: dabble.me/rewind/2026 (https://test/rewind/2026)', opening)
    # The Rewind sits in a shaded box; the plain-text part has no quote mark.
    expect(writer.html).to match(%r{<td bgcolor="#F3F2EC"[^>]*><p style="margin:0;">You wrote 20 entries})
    expect(writer.text).to start_with('You wrote 20 entries')

    other = FactoryBot.create(:user, plan: 'PRO Forever', first_name: 'Bo')
    quiet = rewind.letter.render(rewind.values_for(other), variant: rewind.variant_for(other))
    expect(quiet.subject).to eq("What's new in Dabble Me")
    expect(quiet.markdown).to start_with("#{opening}\n\n")
    expect(quiet.markdown).to include("your photos are handled.\n\n## 🎁 Give someone PRO")
    expect(quiet.html).not_to include('<table')
    expect(quiet.text).not_to include('Rewind is ready', 'You wrote', 'Subscribe to PRO')

    free_writer = FactoryBot.create(:user, plan: 'Free', first_name: 'Cy')
    write_entries(free_writer, 6)
    waiting = rewind.letter.render(rewind.values_for(free_writer), variant: rewind.variant_for(free_writer))
    expect(waiting.subject).to eq("What's New & Your 2026 Rewind")
    expect(waiting.text).to include('You wrote 6 entries in 2026, and your Rewind is waiting: dabble.me/rewind/2026 (https://test/rewind/2026)',
                                    opening, "It's $4 a month, $40 a year, or $99 once for life.", 'Subscribe to PRO (https://test/subscribe)')
    expect(waiting.text).not_to include('Rewind is ready')

    free_quiet = FactoryBot.create(:user, plan: 'Free', first_name: 'Di')
    plain = rewind.letter.render(rewind.values_for(free_quiet), variant: rewind.variant_for(free_quiet))
    expect(plain.subject).to eq("What's new in Dabble Me")
    expect(plain.text).to include('Subscribe to PRO (https://test/subscribe)')
    expect(plain.text).not_to include('You wrote')
    # Only PRO members, who pay already, are asked to pass on a gift.
    [writer, quiet].each { |letter| expect(letter.text).to include("they'll get 3 months of PRO (no card required): https://test/gift/pals") }
    [waiting, plain].each { |letter| expect(letter.text).not_to include('/gift/', 'Give someone') }
    # Everyone gets the same news, PRO features included. The free letters are there to win PRO members, so they
    # don't point out what a free account can do.
    [waiting, plain].each { |letter| expect(letter.text).not_to include("write today's entry on the website") }
    letters = [writer, quiet, waiting, plain]
    expect(rewind.letter).not_to be_unfinished

    letters.each do |letter|
      expect(letter.text).to include('dark mode and On This Day under each entry. Take a look (https://dabble.me/today)', 'Templates: Start each entry', 'AI: Connect your journal to Claude (')
      expect(letter.text).to include('Export your whole journal (https://test/entries/export)', 'once a year as a backup')
      expect(letter.html).to include('<a href="https://test/security">Add a passkey</a>', '<a href="https://dabble.me/settings/templates#library">library</a>')
      # The policies cover the photo checks; the letter only points to them.
      expect(letter.text).to include('The privacy policy (https://dabble.me/privacy) now mentions the additional encryption layer and how your photos are handled.')
      expect(letter.text).not_to match(/abuse/i)
      # No jargon in the words people read; a link's URL can say mcp.
      expect(letter.text.gsub(%r{https?://\S+}, '')).not_to match(/\bbeta\b|MCP|end-to-end/i)
      # Encryption isn't pitched as a feature; only the line about the privacy policy mentions it.
      expect(letter.text.scan(/encrypt/i).size).to eq(1)
      expect(letter.html).to include(%(<a href="#{ApplicationHelper.claude_plugin_directory_url}">Claude</a>), %(<a href="#{ApplicationHelper.chatgpt_plugin_directory_url}">ChatGPT</a>),
                                     '<a href="https://dabble.me/mcp-server">any AI assistant</a>')
      expect(letter.html).to include(%(<a href="#{ApplicationHelper::IOS_APP_STORE_URL}">Get the app</a>))
      # Paul signs off before the news.
      expect(letter.text).to include("I read every one.\n\nHere's to writing things down,\nPaul Arterburn\n\n✨ What's new")
      expect(letter.text).to end_with('please share it on your socials. 🙏')
      # No greeting: it would be "Hi there," for anyone without a first name.
      expect(letter.text).not_to match(/^Hi\b/)
    end
  end

  describe 'the newsletters in this repository' do
    before { stub_const('Newsletter::ROOT', Rails.root.join('newsletters')) }

    Rails.root.join('newsletters').children.select(&:directory?).each do |directory|
      it "#{directory.basename} loads and every letter renders" do
        real = Newsletter.find(directory.basename.to_s)
        real.variants.each do |variant|
          rendered = real.letter.render(real.values_for(pro), variant: variant.name)
          expect(rendered.subject).to be_present
          expect(rendered.html).to be_present
          expect(rendered.html).not_to include('{{')
        end
      end
    end
  end
end
