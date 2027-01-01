require 'rails_helper'

RSpec.describe EntriesController, type: :controller do
  include ActiveSupport::Testing::TimeHelpers
  include_context 'has all objects'

  # Initiate objects
  before :each do
    user
    entry
    not_my_entry
  end

  describe 'index' do
    it 'should redirect to sign in if not logged in' do
      get :index
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    it 'should show entries' do
      sign_in user
      get :index
      expect(response.status).to eq 200
      expect(response.body).to have_content(entry.formatted_body)
      expect(response.body).not_to have_content(not_my_entry.formatted_body)
    end

    it 'should clamp per page to a sane maximum' do
      sign_in user
      get :index, params: { per: 500 }
      expect(response.status).to eq 200
      expect(controller.send(:index_per_page)).to eq 50
    end

    it 'ignores a nested per param instead of erroring' do
      sign_in user
      get :index, params: { per: { nested: '1' } }
      expect(response.status).to eq 200
      expect(controller.send(:index_per_page)).to eq Kaminari.config.default_per_page
    end

    it 'rejects a nested group param instead of erroring' do
      sign_in user
      get :index, params: { group: { nested: '1' } }
      expect(response).to redirect_to(entries_path)
      expect(flash[:alert]).to eq('Invalid date format')
    end

    it 'rejects a multi-line subgroup instead of interpolating it into SQL' do
      sign_in user
      get :index, params: { group: 'emotion', subgroup: "2020\n' OR '1'='1" }
      expect(response).to redirect_to(entries_path)
      expect(flash[:alert]).to eq('Invalid date format')
    end
  end

  describe 'reflection' do
    include_context 'reflections configured'

    let(:claude_url) { ReflectionHelpers::CLAUDE_MESSAGES_URL }
    let(:ai_entry) { FactoryBot.create(:entry, user: paid_user_ai, body: '<p>Ran my first mile today.</p>', date: 2.days.ago) }

    it 'is not available without AI enabled' do
      sign_in user
      post :reflection, params: { id: entry.id }
      expect(response).to have_http_status(:forbidden)
      expect(WebMock).not_to have_requested(:post, claude_url)
    end

    it "won't reflect on someone else's entry" do
      sign_in paid_user_ai
      post :reflection, params: { id: entry.id }
      expect(response).to redirect_to(entries_path)
      expect(WebMock).not_to have_requested(:post, claude_url)
    end

    it 'is off when no reflection model is set' do
      ENV['REFLECTION_MODEL'] = nil
      sign_in paid_user_ai
      post :reflection, params: { id: ai_entry.id }
      expect(response).to have_http_status(:service_unavailable)
      expect(WebMock).not_to have_requested(:post, claude_url)
    end

    it 'returns the reflection as sanitized HTML and leaves the entry alone' do
      sign_in paid_user_ai
      paid_user_ai.agree_to_reflections!
      stub_claude("That's a milestone.\n\n**What made today the day it clicked?** <script>alert(1)</script>")

      expect { post :reflection, params: { id: ai_entry.id } }.not_to(change { ai_entry.reload.body })

      expect(response).to have_http_status(:ok)
      html = JSON.parse(response.body)['html']
      expect(html).to include('<strong>What made today the day it clicked?</strong>')
      expect(html).not_to include('<script')
      body = claude_request_body
      expect(body['model']).to eq('claude-opus-5-5')
      expect(body).not_to have_key('tools')
      expect(claude_message_texts(body).last).to include('Ran my first mile today.')
    end

    it "sends nothing until they agree, then remembers it beside their other settings, even when Claude fails" do
      paid_user_ai.update!(app_settings_hash: { "widget_content" => "prompt" })
      sign_in paid_user_ai
      allow(Sentry).to receive(:capture_exception)
      stub_claude("", status: 529)

      post :reflection, params: { id: ai_entry.id }
      expect(response).to have_http_status(:forbidden)
      expect(paid_user_ai.reload).not_to be_agreed_to_reflections
      expect(WebMock).not_to have_requested(:post, claude_url)

      post :reflection, params: { id: ai_entry.id, agreed: "true" }
      expect(paid_user_ai.reload).to be_agreed_to_reflections
      expect(paid_user_ai.app_settings_hash["widget_content"]).to eq("prompt")
    end

    context "with a monthly limit" do
      let(:pro_entry) { FactoryBot.create(:entry, user: paid_user, body: "<p>Ran my first mile today.</p>", date: 2.days.ago) }

      def log_cost(cost, at: 1.day.ago)
        AiUsage.create!(user: paid_user, model: "claude-opus-5-5", cost_usd: cost, created_at: at)
      end

      before do
        travel_to Time.utc(2026, 6, 10, 18)
        paid_user.update!(send_timezone: "Pacific Time (US & Canada)")
        paid_user.agree_to_reflections!
        sign_in paid_user
        stub_claude("Nice.") # costs $0.0008
      end

      it "stops a PRO account once its month's reflections cost the limit, without asking Claude" do
        log_cost(AiUsage::MONTHLY_LIMIT_USD - 0.0005)
        post :reflection, params: { id: pro_entry.id }
        expect(response).to have_http_status(:ok)

        post :reflection, params: { id: pro_entry.id }
        expect(response).to have_http_status(:too_many_requests)
        expect(JSON.parse(response.body)["error"]).to end_with("You can ask for more on July 1.")
        expect(WebMock).to have_requested(:post, claude_url).once
      end

      it "starts again on the first of the month where the writer is" do
        log_cost(5, at: Time.utc(2026, 6, 1, 6, 59)) # 11:59 PM on May 31
        post :reflection, params: { id: pro_entry.id }
        expect(response).to have_http_status(:ok)
      end

      it "counts a reflection with no recorded cost" do
        log_cost(AiUsage::MONTHLY_LIMIT_USD - 0.01)
        log_cost(nil)
        post :reflection, params: { id: pro_entry.id }
        expect(response).to have_http_status(:too_many_requests)
      end
    end

    context "with a crisis line" do
      let(:dark_entry) { FactoryBot.create(:entry, user: paid_user_ai, body: "<p>I just want to die.</p>", date: 2.days.ago) }

      def support = JSON.parse(response.body)["support"]

      before do
        sign_in paid_user_ai
        paid_user_ai.agree_to_reflections!
      end

      it "comes with the reflection when the entry has one of the phrases" do
        stub_claude("I'm glad you wrote this down.")
        post :reflection, params: { id: dark_entry.id, time_zone: "America/New_York" }
        expect(support).to include("tel:988", "sms:988", "call 911")
        expect(JSON.parse(response.body)["html"]).to include("glad you wrote this down")
      end

      it "comes when only Claude noticed, without Claude's mark" do
        stub_claude("[support]\n\nThat sounds heavy.")
        post :reflection, params: { id: ai_entry.id, time_zone: "Europe/London" }
        expect(support).to include("Samaritans", "tel:116123")
        expect(JSON.parse(response.body)["html"]).to eq("<p>That sounds heavy.</p>\n")
      end

      it "comes when Claude fails or the month's reflections are used up" do
        allow(Sentry).to receive(:capture_exception)
        stub_claude("", status: 529)
        post :reflection, params: { id: dark_entry.id }
        expect(response).to have_http_status(:bad_gateway)
        expect(support).to be_present

        allow(AiUsage).to receive(:monthly_limit_reached?).and_return(true)
        post :reflection, params: { id: dark_entry.id }
        expect(response).to have_http_status(:too_many_requests)
        expect(support).to be_present
      end

      it "links to every country's helplines where we don't know one" do
        stub_claude("Hello.")
        post :reflection, params: { id: dark_entry.id, time_zone: "Asia/Tokyo" }
        expect(support).to include(CrisisSupport::DIRECTORY, "your local emergency number")
        expect(support).not_to include("988")
      end

      it "stays away on an ordinary entry" do
        stub_claude("Nice.")
        post :reflection, params: { id: ai_entry.id }
        expect(JSON.parse(response.body)).not_to have_key("support")
      end

      it "leaves nothing in the log that says it was shown" do
        log = StringIO.new
        logger = ActiveSupport::Logger.new(log)
        Rails.logger.broadcast_to(logger)
        stub_claude("[support]\n\nHello.")
        post :reflection, params: { id: dark_entry.id }
        expect(support).to be_present
        expect(log.string).not_to match(/crisis|\[support\]|suicid|want to die/i)
      ensure
        Rails.logger.stop_broadcasting_to(logger)
      end
    end

    it 'says so when Claude fails, without retrying' do
      sign_in paid_user_ai
      allow(Sentry).to receive(:capture_exception)
      paid_user_ai.agree_to_reflections!
      stub_claude('', status: 529)

      post :reflection, params: { id: ai_entry.id }

      expect(response).to have_http_status(:bad_gateway)
      expect(JSON.parse(response.body)['error']).to eq("The AI service didn't respond. Try again in a minute.")
      expect(Sentry).to have_received(:capture_exception).with(kind_of(RubyLLM::Error), level: :info)
      expect(WebMock).to have_requested(:post, claude_url).once
    end
  end

  describe 'show' do
    before { sign_in user }

    it 'shows an entry stored at a non-midnight datetime for that calendar day' do
      entry.update_columns(date: Time.utc(2026, 7, 17, 15, 30, 0), body: '<p>UniqueShowBody999</p>')

      get :show, params: { year: 2026, month: 7, day: 17 }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('UniqueShowBody999')
      expect(flash[:alert]).to be_blank
    end

    it 'shows a timezone beginning-of-day entry for that calendar day' do
      tz = ActiveSupport::TimeZone[user.send_timezone]
      day = Date.new(2026, 7, 17)
      entry.update_columns(
        date: tz.local(day.year, day.month, day.day).beginning_of_day,
        body: '<p>McpStyleShowBody</p>'
      )

      get :show, params: { year: 2026, month: 7, day: 17 }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('McpStyleShowBody')
    end

    it "links #tags in a PRO user's entry to search, but not a free user's" do
      paid_entry.update_columns(date: Time.utc(2026, 11, 10), body: '<p>#Leo showered and made eggs.</p>')
      entry.update_columns(date: Time.utc(2026, 11, 10), body: '<p>#Leo showered and made eggs.</p>')

      sign_in paid_user
      get :show, params: { year: 2026, month: 11, day: 10 }
      expect(Capybara.string(response.body)).to have_css('.s-journal-text a.s-entry-hashtag[href="/search?search%5Bterm%5D=%23Leo"]', exact_text: 'Leo')

      sign_in user
      get :show, params: { year: 2026, month: 11, day: 10 }
      expect(response.body).to include('#Leo showered')
      expect(response.body).not_to include('s-entry-hashtag')
    end

    # Christmas in a few years, on the page of the one from 2025.
    def christmases(owner)
      owner.entries.destroy_all
      [2022, 2024, 2025, 2026].map { |year| FactoryBot.create(:entry, user: owner, date: Date.new(year, 12, 25), body: "<p>Christmas #{year}</p>") }
      get :show, params: { year: 2025, month: 12, day: 25 }
      Nokogiri::HTML(response.body)
    end

    it 'shows the start of the same day in other years under a PRO entry, each a link to it' do
      travel_to Time.utc(2026, 12, 27, 18)
      sign_in paid_user
      others = christmases(paid_user).css('section[aria-labelledby=other-years] li')

      expect(others.map { |other| other.at_css('h3').text })
        .to eq(['December 2026 • 2 days ago', 'December 2024 • 2 years ago', 'December 2022 • 4 years ago'])
      expect(others.map { |other| other.at_css('.line-clamp-3').text }).to eq(['Christmas 2026', 'Christmas 2024', 'Christmas 2022'])
      expect(others.map { |other| other.css('a, button').pluck('href') })
        .to eq([['/entries/2026/12/25'], ['/entries/2024/12/25'], ['/entries/2022/12/25']])
    end

    it 'tells a free account how many entries the day has in other years, without showing them' do
      sign_in user
      page = christmases(user)

      expect(page.at_css('.s-pro-card h2').text).to eq('3 other entries from December 25')
      expect(page.at_css('.s-pro-card a')['href']).to eq(subscribe_path)
      expect(page.text).to include('Christmas 2025')
      expect(page.text).not_to include('Christmas 2024')
    end

    it 'leads back to the list the entry was opened from, or else to its month in the Journal' do
      sign_in user
      entry.update_columns(date: Time.utc(2026, 7, 17))
      back = lambda do |referrer|
        request.headers['Referer'] = referrer
        get :show, params: { year: 2026, month: 7, day: 17 }
        link = Nokogiri::HTML(response.body).at_css('article header a')
        [link['aria-label'], link['href']]
      end

      expect(back.call('http://test.host/search?search%5Bterm%5D=snow')).to eq(['Back to Search', "/search?search%5Bterm%5D=snow#entry-#{entry.id}"])
      expect(back.call('http://test.host/today')).to eq(['Back to Today', "/today#entry-#{entry.id}"])
      expect(back.call('http://test.host/entries?page=3')).to eq(['Back to Journal', "/entries?page=3#entry-#{entry.id}"])

      month = ['Back to Journal', "/entries/2026/07#entry-#{entry.id}"]
      [nil, 'http://test.host/entries/2026/7/16', 'http://test.host/no/such/page', 'http://test.host/entries/%zz', 'http://test.host/admin/users',
       'http://test.host//today', '/today', 'https://elsewhere.example/today', 'http://['].each do |referrer|
        expect(back.call(referrer)).to eq(month)
      end
    end

    it 'redirects with Entry not found when no entry exists that day' do
      get :show, params: { year: 2099, month: 1, day: 1 }

      expect(response).to redirect_to(entries_path)
      expect(flash[:alert]).to eq('Entry not found.')
    end
  end

  describe 'edit' do
    it 'should redirect to sign in if not logged in' do
      get :edit, params: { id: entry.id }
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    it 'should edit entry' do
      sign_in user
      get :edit, params: { id: entry.id }
      expect(response.status).to eq 200
      expect(response.body).to have_content(entry.formatted_body)
    end

    it "shows a < or > in the words as they were written" do
      paid_entry.update!(body: "<p>Use &lt;b&gt; for <b>bold</b></p>")
      sign_in paid_user
      get :edit, params: { id: paid_entry.id }

      expect(Nokogiri::HTML(response.body).at_css("textarea").text.strip).to eq("<p>Use &lt;b&gt; for <b>bold</b></p>")
    end
  end

  describe 'new' do
    it 'should redirect to sign in if not logged in' do
      get :new
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    it 'should let me create an entry' do
      sign_in paid_user
      get :new, params: { day: 40.days.ago.to_date.iso8601 }
      expect(response.status).to eq 200
      expect(response.body).to have_content("New Entry")
    end

    context 'in the morning (up to 10 AM in the journal\'s time zone)' do
      let(:zone) { Time.find_zone(paid_user.send_timezone) }
      let(:date_field) { Nokogiri::HTML(response.body).at_css('input[name="entry[date]"]')['value'] }

      before { sign_in paid_user }

      it 'dates the new entry yesterday when yesterday has no entry' do
        travel_to zone.local(2026, 6, 20, 8, 30) do
          get :new
          expect(date_field).to eq 'June 19, 2026'
        end
      end

      it 'dates it today when yesterday is written' do
        create(:entry, user: paid_user, date: Date.new(2026, 6, 19).to_s)
        travel_to zone.local(2026, 6, 20, 8, 30) do
          get :new
          expect(date_field).to eq 'June 20, 2026'
        end
      end

      it 'dates it today after 10 AM' do
        travel_to zone.local(2026, 6, 20, 10, 1) do
          get :new
          expect(date_field).to eq 'June 20, 2026'
        end
      end

      it 'keeps a day asked for by name' do
        travel_to zone.local(2026, 6, 20, 8, 30) do
          get :new, params: { day: '2026-06-01' }
          expect(date_field).to eq 'June 1, 2026'
        end
      end
    end
  end

  describe 'create' do
    let(:params) do
      { entry: {
        entry: 'Testing body',
        date: Time.now,
        image_url: 'https://dabble.me/favicon-32x32.png' } }
    end

    it 'should redirect to sign in if not logged in' do
      expect { post :create, params: params }.not_to change { Entry.count }
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    it "refuses PRO's form from a free user, and sends them to their own" do
      sign_in user
      expect { post :create, params: params }.not_to change { Entry.count }
      expect(response).to redirect_to(new_entry_path)
      expect(flash[:alert]).to include("Subscribe to PRO")
    end

    it "doesn't record a writing prompt, which a page opened before December 2026 still sends" do
      sign_in paid_user
      prompt = Inspiration.create!(category: "Question", body: "What surprised you today?")
      2.times do
        post :create, params: { entry: { entry: "A fox", date: Date.new(2027, 4, 3), inspiration_id: prompt.id } }
      end
      expect(paid_user.entries.find_by(date: Date.new(2027, 4, 3).all_day)).to have_attributes(body: "A fox<hr>A fox", inspiration_id: nil)
    end

    it 'does not download remote_image_url posted by the browser' do
      sign_in user
      user.plan = 'PRO PayHere Monthly'
      user.save
      expect_any_instance_of(Entry).not_to receive(:remote_image_url=)
      expect(SafeRemoteFetch).not_to receive(:fetch)

      expect do
        post :create, params: {
          entry: {
            entry: 'No remote fetch',
            date: Date.new(2027, 4, 2),
            remote_image_url: 'http://169.254.169.254/latest/meta-data'
          }
        }
      end.to change { user.entries.count }.by(1)

      created = user.entries.unscope(:order).order(id: :desc).first
      expect(created.body).to include('No remote fetch')
      expect(created[:image]).to be_blank
      expect(a_request(:get, %r{169\.254\.169\.254})).not_to have_been_made
    end

    it 'should let me create an entry if paid user' do
      sign_in user
      user.plan = 'PRO PayHere Monthly'
      user.save
      params[:entry][:date] = Date.new(2027, 3, 15)
      expect { post :create, params: params }.to change { Entry.count }.by(1)
      expect(response.status).to eq 302
      expect(response).to redirect_to(day_entry_url(year: 2027, month: 3, day: 15))
    end

    it 'should merge into an existing same-day entry if paid user' do
      sign_in paid_user
      existing = paid_user.entries.create!(date: Time.utc(2026, 8, 1, 15, 0, 0), body: '<p>Morning</p>')
      merge_params = {
        entry: {
          entry: 'Afternoon addition',
          date: Time.utc(2026, 8, 1, 9, 0, 0)
        }
      }

      expect { post :create, params: merge_params }.not_to change { Entry.count }
      expect(response).to redirect_to(day_entry_url(year: 2026, month: 8, day: 1))
      expect(existing.reload.body).to include('Morning')
      expect(existing.body).to include('Afternoon addition')
    end

    it 'adds a photo posted alone to the day\'s entry instead of starting a second one' do
      sign_in paid_user
      existing = paid_user.entries.create!(date: Time.utc(2026, 8, 2), body: '<p>Words</p>')
      file = Tempfile.new(['photo', '.jpg'])
      file.write('jpeg bytes')
      file.rewind
      photo = Rack::Test::UploadedFile.new(file.path, 'image/jpeg', original_filename: 'photo.jpg')
      # The day's entry is marked as uploading first, so the photo goes through the collage job.
      allow(controller).to receive(:collage_from_attachments).and_return(['https://x.test/photo.jpg'])
      allow(ImageCollageJob).to receive(:perform_later)

      expect do
        post :create, params: { entry: { entry: '', date: Time.utc(2026, 8, 2), image: [photo] } }
      end.not_to change { Entry.count }
      expect(ImageCollageJob).to have_received(:perform_later).with(existing.id, urls: ['https://x.test/photo.jpg'])
      expect(response).to redirect_to(day_entry_url(year: 2026, month: 8, day: 2))
      expect(existing.reload.body).to eq('<p>Words</p>')
    end
  end

  describe "update with a date that already has an entry" do
    let(:other) { create(:entry, user: paid_user, date: Time.utc(2026, 8, 3), body: "Other day") }

    before do
      sign_in paid_user
      stub_stored_photos
      paid_entry.update_columns(image: "moved.jpg")
      allow(ImageCollageJob).to receive(:perform_later)
    end

    def move(**changes)
      patch :update, params: { id: paid_entry.id, entry: { entry: "Moved words", date: other.date, **changes } }
    end

    let(:moved_photo) { { date: paid_entry.date.iso8601, image: "moved.jpg" } }

    it "takes the entry's photo along" do
      moved_photo
      move

      expect(Entry.exists?(paid_entry.id)).to be(false)
      expect(a_request(:delete, /moved\.jpg/)).not_to have_been_made
      expect(other.reload.body).to include("Other day", "Moved words")
      expect(other).to be_uploading_image
      expect(ImageCollageJob).to have_received(:perform_later).once.with(other.id, urls: [], moved_photo: moved_photo)
    end

    it "adds a newly picked photo to it" do
      photo = Rack::Test::UploadedFile.new(StringIO.new(jpeg_bytes(photo_like(1))), "image/jpeg", original_filename: "new.jpg")
      allow(UploadToS3).to receive(:new).and_return(instance_double(UploadToS3, call: double(public_url: "https://cdn.example.com/new.jpg")))

      move(image: [photo])

      expect(ImageCollageJob).to have_received(:perform_later).once.with(other.id, urls: ["https://cdn.example.com/new.jpg"], moved_photo: moved_photo)
    end

    it "takes a photo without words along too" do
      move(entry: "")

      expect(Entry.exists?(paid_entry.id)).to be(false)
      expect(other.reload).to have_attributes(body: "Other day", uploading_image?: true)
      expect(ImageCollageJob).to have_received(:perform_later).once.with(other.id, urls: [], moved_photo: { date: paid_entry.date.iso8601, image: "moved.jpg" })
    end

    it "waits while the entry's own photo is still being saved" do
      paid_entry.update!(uploading_image: true)

      move

      expect(response).to have_http_status(:unprocessable_content)
      expect(paid_entry.reload.body).not_to include("Moved words")
      expect(other.reload.body).to eq("Other day")
    end

    it "says when a picked file isn't a photo" do
      move(image: ["", Rack::Test::UploadedFile.new(StringIO.new("words"), "image/jpeg", original_filename: "notes.txt")])

      expect(flash[:alert]).to include("couldn't read one of the photos")
      expect(ImageCollageJob).to have_received(:perform_later).once.with(other.id, urls: [], moved_photo: moved_photo)
    end

    it "deletes the photo with the entry when it's being removed" do
      move(remove_image: "1")

      expect(Entry.exists?(paid_entry.id)).to be(false)
      expect(a_request(:delete, /moved\.jpg/)).to have_been_made.at_least_once
      expect(ImageCollageJob).not_to have_received(:perform_later)
      expect(other.reload).not_to be_uploading_image
    end
  end

  it "adds only words to a day whose photo is still being saved, when no file was picked" do
    sign_in paid_user
    allow(ImageCollageJob).to receive(:perform_later)
    paid_entry.update!(uploading_image: true)

    post :create, params: { entry: { entry: "More words", date: paid_entry.date, image: [""] } }
    patch :update, params: { id: paid_entry.id, entry: { entry: "Edited", date: paid_entry.date, image: [""] } }

    expect(paid_entry.reload).to have_attributes(body: "Edited", uploading_image?: true)
    expect(ImageCollageJob).not_to have_received(:perform_later)
  end

  describe "update on a free account" do
    it "saves an entry that has a photo, and leaves the photo and words alone" do
      stub_stored_photos
      sign_in user
      entry.update_columns(image: "photo.jpg")
      words = entry.body

      patch :update, params: { id: entry.id, entry: { entry: "Changed", date: "August 9, 2026", remove_image: "1" } }

      expect(response).to redirect_to(day_entry_url(year: 2026, month: 8, day: 9))
      expect(entry.reload).to have_attributes(body: words, image_stored?: true, uploading_image?: false)
    end
  end

  describe 'update with a blank body' do
    let(:blank_params) do
      { id: paid_entry.id, entry: { entry: '', date: paid_entry.date.strftime('%B %-d, %Y') } }
    end

    before do
      paid_entry
      sign_in paid_user
    end

    it 'deletes the entry and returns to the page the edit started from' do
      return_to = entries_calendar_url
      expect { put :update, params: blank_params, session: { return_to: return_to } }.to change { Entry.count }.by(-1)
      expect(response).to redirect_to(return_to)
      expect(flash[:notice]).to eq("Entry deleted")
    end

    it "keeps an entry that has a photo, until the photo is removed too" do
      stub_stored_photos
      paid_entry.update_columns(image: "photo.jpg")

      expect { put :update, params: blank_params }.not_to change { Entry.count }
      expect(paid_entry.reload).to have_attributes(body: "", image_stored?: true)

      expect { put :update, params: blank_params.deep_merge(entry: { remove_image: "1" }) }.to change { Entry.count }.by(-1)
    end

    it 'falls back to entries when the stored location is another host' do
      put :update, params: blank_params, session: { return_to: 'https://evil.example/phish' }
      expect(response).to redirect_to(entries_path)
    end

    it 'falls back to entries when no location was stored' do
      put :update, params: blank_params
      expect(response).to redirect_to(entries_path)
    end
  end

  describe 'destroy' do
    it 'should redirect to sign in if not logged in' do
      delete :destroy, params: { id: entry.id }
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    it "deletes a free user's own entries (editing is PRO, deleting isn't)" do
      sign_in user
      expect(user).to be_is_free
      expect { delete :destroy, params: { id: entry.id } }.to change { Entry.count }.by(-1)
      expect(response).to redirect_to(entries_path)
    end

    it 'should delete pro user entries' do
      sign_in user
      user.plan = 'PRO PayHere Monthly'
      user.save
      expect { delete :destroy, params: { id: entry.id } }.to change { Entry.count }.by(-1)
    end

    it "should not delete entries that are not the user's" do
      sign_in user
      expect { delete :destroy, params: { id: not_my_entry.id } }.not_to change { Entry.count }
    end
  end

  describe 'today' do
    it 'should redirect to sign in if not logged in' do
      get :today
      expect(response.status).to eq 302
      expect(response).to redirect_to(new_user_session_url)
    end

    def write(owner, body, date)
      FactoryBot.create(:entry, user: owner, body: body, date: date)
    end

    # A PRO account with no entries of its own yet.
    let(:pro) { FactoryBot.create(:user, plan: 'PRO Monthly PayHere') }
    let(:today) { Time.now.in_time_zone(pro.send_timezone).to_date }

    it "asks someone with no entries yet (the first page after signing up) for one, free or PRO" do
      [pro, FactoryBot.create(:user, plan: 'Free')].each do |user|
        sign_in user
        get :today
        page = Nokogiri::HTML(response.body)

        expect(page.at_css('h1').text.strip).to eq "How’s your day going?"
        expect(page.at_css("form[action='#{today_entry_path}'] textarea[name='body']")).to be_present
        expect(response.body).to include("We just emailed", user.email)
        expect(page.at_css(%(a[href="#{ApplicationHelper::IOS_APP_STORE_URL}"])).text).to eq 'Download on the App Store'
      end
    end

    it "doesn't say an email just went out once the account is a few days old" do
      sign_in FactoryBot.create(:user, plan: 'Free', created_at: 5.days.ago)
      get :today

      expect(response.body).to include("How’s your day going?", "Reply to any email we send to")
      expect(response.body).not_to include("We just emailed")
    end

    it "leaves the iOS app out for someone who signed up in it" do
      pro.update!(signup_platform: 'ios_app')
      sign_in pro
      get :today
      expect(response.body).to include("How’s your day going?")
      expect(response.body).not_to include(ApplicationHelper::IOS_APP_STORE_URL)
    end

    it "leaves the iOS app out on Android" do
      sign_in pro
      request.user_agent = 'Mozilla/5.0 (Linux; Android 15; Pixel 9) Chrome/140.0 Mobile Safari/537.36'
      get :today
      expect(response.body).to include("How’s your day going?")
      expect(response.body).not_to include(ApplicationHelper::IOS_APP_STORE_URL)
    end

    # What stands over each entry from the past.
    def headings
      Nokogiri::HTML(response.body).css('.s-look-back h3').map(&:text)
    end

    it "shows today's entry with its menu in place of the prompt, and no older entry" do
      sign_in pro
      write(pro, 'Something from last week', today - 6)
      mine = write(pro, 'What I wrote today', today)
      allow_any_instance_of(Api::Throwback).to receive(:entry).and_return(nil)
      get :today
      page = Capybara.string(response.body)

      expect(response.status).to eq 200
      expect(page).to have_css('h1', text: today.strftime('%A, %B %-d'))
      expect(page).to have_css("#entry-#{mine.id} .s-journal-text", text: 'What I wrote today')
      expect(page).to have_css("a[href='#{edit_entry_path(mine)}']", visible: :all)
      expect(page).not_to have_content('Something from last week')
      expect(page).not_to have_content("Write Today's Entry")
      expect(page).not_to have_content("Write Yesterday's Entry")
      expect(page).not_to have_content(entry.formatted_body)
    end

    it "asks for an entry when today has none, with the day's prompt, and shows no older entry in its place" do
      Inspiration.where.not(category: 'Tip').delete_all
      prompt = Inspiration.create!(category: 'Question', body: 'What made you <em>laugh</em>?')
      sign_in pro
      write(pro, 'Something from last week', today - 6)
      allow_any_instance_of(Api::Throwback).to receive(:entry).and_return(nil)
      get :today
      page = Capybara.string(response.body)

      expect(page).to have_css('h2', text: "Today's prompt")
      expect(page).to have_css('p', exact_text: 'What made you laugh?')
      expect(page).to have_link('What made you laugh?', href: new_entry_path(day: today.iso8601, prompt: prompt.id, answer: 1))
      expect(page).to have_link("Write Today's Entry", href: new_entry_path(day: today.iso8601, prompt: prompt.id))
      expect(page).not_to have_content('Something from last week')
    end

    it "offers yesterday's entry too when it isn't written, for PRO accounts only" do
      yesterday = new_entry_path(day: (today - 1).iso8601)
      sign_in pro
      write(pro, 'Something from last week', today - 6)
      get :today
      expect(response.body).to have_link("Write Yesterday's Entry", href: yesterday)

      write(pro, 'What I wrote yesterday', today - 1)
      get :today
      expect(response.body).not_to have_link("Write Yesterday's Entry")

      sign_in user
      get :today
      expect(response.body).not_to have_link("Write Yesterday's Entry")
    end

    it "has the way to a random entry on a Free account only" do
      { pro => false, FactoryBot.create(:user, plan: 'Free') => true }.each do |owner, offered|
        write(owner, 'Something from last week', today - 6)
        sign_in owner
        get :today
        expect(Capybara.string(response.body).has_link?('Show me a random entry', href: random_entry_path)).to be offered
      end
    end

    it 'shows which of the last five days have an entry, in the top bar on phones and by the date elsewhere' do
      sign_in pro
      [1, 3, 9].each { |days| write(pro, 'A day', today - days) }
      get :today
      page = Nokogiri::HTML(response.body)
      button = page.at_css('.site-header button.last-five-days')
      link = page.at_css('a.last-five-days')

      expect(button.text.squish).to eq('Month and year: you wrote on 2 of the last 5 days')
      panel = page.at_css("##{button['aria-controls']}").text.squish
      expect(panel).to match(/#{today.strftime('%B')}/)
      # Early in a new year the last five days can all fall in the year before, so the year card is absent until this year has an entry.
      expect(panel).to match(/#{today.year} Rewind \d entr|Stats for \d+ entr/)
      expect([link.text.squish, link['title']]).to eq(['Stats', 'You wrote on 2 of the last 5 days'])
      years = pro.entries.pluck(:date).map(&:year).uniq
      expect(link['href']).to eq(rewind_path(years.one? ? years.first : 'all'))
      [button, link].each do |days|
        expect(days.css('.last-five-days__day').map { |day| day['class'].include?('is-written') }).to eq([false, true, false, true, false])
      end
    end

    it "shows the last five days by the date until today is written, then the entry's menu there" do
      sign_in pro
      shown = lambda do
        get :today
        page = Nokogiri::HTML(response.body)
        ['a.last-five-days', 'h1 + .j-entry-menu', '.site-header button.last-five-days'].map { |css| page.css(css).size }
      end

      expect(shown.call).to eq([0, 0, 0])
      write(pro, 'A day', today - 1)
      expect(shown.call).to eq([1, 0, 1])
      write(pro, 'A day', today)
      expect(shown.call).to eq([0, 1, 1])
    end

    it "says when the last entry was if they're all empty, by the month past 30 days" do
      sign_in pro
      write(pro, 'A day', Date.new(2026, 11, 10))
      write(pro, 'A day still to come', Date.new(2027, 6, 1))
      notes = [[2026, 11, 14], [2026, 11, 15], [2026, 12, 10], [2026, 12, 11], [2027, 1, 5]].map do |date|
        travel_to(Time.zone.local(*date, 18)) { get :today }
        page = Nokogiri::HTML(response.body)
        [page.at_css('a.last-five-days')['title'], page.at_css('#month-and-year p').text]
      end

      expect(notes.map(&:first)).to eq(['You wrote on 1 of the last 5 days', 'You last wrote 5 days ago', 'You last wrote 30 days ago',
                                        'You last wrote in November', 'You last wrote in November 2026'])
      expect(notes.drop(1)).to all(satisfy { |hint, line| hint == line })
      expect(notes.first.last).to include('so far')
    end

    it 'shows them empty with none written, and how many entries there are in all' do
      sign_in pro
      ['2026-11-30', '2026-12-10', '2025-06-01'].each { |day| write(pro, 'A day', Date.parse(day)) }
      travel_to(Time.zone.local(2026, 12, 20, 18)) { get :today }
      page = Capybara.string(response.body)

      expect(page).to have_css('.last-five-days', count: 2).and have_css('.last-five-days__day', count: 10).and have_no_css('.is-written')
      expect(page).to have_css('#year-so-far p', text: '2 entries so far, on 1% of days')
      expect(page).to have_css("#year-so-far h2 a[href='#{rewind_path(2026)}']", text: '2026 Rewind')
      expect(page).to have_css("#all-stats[href='#{rewind_path('all')}']", text: 'Stats for 3 entries since 2025')
    end

    it "leaves out the stats for all years while there's only this one" do
      sign_in pro
      ["2026-11-30", "2026-12-10"].each { |day| write(pro, "A day", Date.parse(day)) }
      travel_to(Time.zone.local(2026, 12, 20, 18)) { get :today }

      expect(response.body).to have_css("#year-so-far h2 a[href='#{rewind_path(2026)}']").and have_no_css("#all-stats")
    end

    it 'tells a free account how many entries it has from this day, without showing them' do
      free = FactoryBot.create(:user, plan: 'Free')
      sign_in free
      write(free, 'One year back', today.prev_year(1))
      write(free, 'Five years back', today.prev_year(5))
      write(free, 'Same year, other day', today - 40)
      allow_any_instance_of(Api::Throwback).to receive(:entry).and_return(nil)
      get :today
      note = Nokogiri::HTML(response.body).at_css('.s-pro-card')

      expect(note.text.squish).to include("2 entries from #{today.strftime('%B %-d')}", 'PRO brings them back to you here each year.')
      expect(note.at_css('a')['href']).to eq(subscribe_path)
      expect(response.body).not_to include('One year back', 'Five years back')
    end

    context "when a free account has nothing from this day" do
      let(:free) { FactoryBot.create(:user, plan: "Free") }

      # What stands under Rewind on December 27, with entries from these days.
      def teaser(*days)
        days.each { |day| write(free, day == Date.new(2026, 12, 27) ? "New words" : "Old words", day) }
        sign_in free
        travel_to(Time.zone.local(2026, 12, 27, 18)) { get :today }
        expect(response.body).not_to include("Old words")
        expect(Capybara.string(response.body)).to have_link("Show me a random entry", href: random_entry_path, count: 1)
        Nokogiri::HTML(response.body).at_css("section[aria-labelledby='look-back']")
      end

      it "says how much there is to look back on, and since when" do
        text = teaser(Date.new(2019, 3, 3), *(1..4).map { |month| Date.new(2026, month, 2) })
        expect(text.text.squish).to include("Rewind 5 entries to look back on Your first is from March 2019. PRO brings one back")
        expect(text.at_css("a[href='#{subscribe_path}']")).to be_present
      end

      it "names the day of the first one in a journal from this year, and doesn't count today's" do
        text = teaser(Date.new(2026, 12, 7), *(8..11).map { |day| Date.new(2026, 12, day) }, Date.new(2026, 12, 27))
        expect(text.text.squish).to include("5 entries to look back on Your first is from December 7.")
      end

      it "says there's one from a month ago, before one from a week ago" do
        days = (1..4).map { |day| Date.new(2026, 12, day) }
        expect(teaser(*days, Date.new(2026, 12, 20)).text).to include("You wrote a week ago today")
        expect(teaser(Date.new(2026, 11, 27)).text).to include("You wrote a month ago today")
      end

      it "has only the random entry with fewer than five" do
        expect(teaser(*(1..4).map { |day| Date.new(2026, 12, day) })).to be_nil
      end
    end

    it 'links to the stats of a year with entries, early in a new one too' do
      sign_in pro
      write(pro, 'New Year’s Eve', Date.new(2026, 12, 31))
      travel_to Time.zone.local(2027, 1, 2, 18) do
        get :today
        page = Capybara.string(response.body)
        expect(page).to have_css(".last-five-days[href='#{rewind_path(2026)}']")
        expect(page).to have_css("#this-month").and have_no_css("#year-so-far")
        expect(page).to have_css("#all-stats[href='#{rewind_path(2026)}']", text: 'Stats for 1 entry since 2026')
        expect(page).not_to have_css("a[href='#{rewind_path(2027)}']")
      end
    end

    it "invites a look back on the year from December 10 to January 10, as in the iOS app" do
      sign_in pro
      5.times { |days| write(pro, 'A day', Date.new(2026, 6, 1) + days) }
      cards = [[2026, 12, 9], [2026, 12, 10], [2027, 1, 10], [2027, 1, 11]].map do |date|
        travel_to(Time.zone.local(*date, 18)) { get :today }
        card = Nokogiri::HTML(response.body).at_css('#year-rewind')
        [card['href'], card.text.squish] if card
      end

      path = rewind_path(2026, from: "today")
      expect(cards).to eq([nil, [path, '2026 Rewind'], [path, '2026 Rewind'], nil])
    end

    it "takes that invitation away five days after it's first opened" do
      sign_in pro
      5.times { |days| write(pro, 'A day', Date.new(2026, 6, 1) + days) }
      invited = lambda do |day|
        travel_to(Time.zone.local(2026, 12, day, 18)) { get :today }
        Nokogiri::HTML(response.body).at_css('#year-rewind').present?
      end
      open_from = ->(day, **from) { travel_to(Time.zone.local(2026, 12, day, 18)) { get :review, params: { year: 2026, **from } } }

      open_from.call(10)
      expect(invited.call(17)).to be(true) # from Stats, not the invitation
      open_from.call(18, from: 'today')
      open_from.call(21, from: 'today') # doesn't start over
      expect([22, 23, 31].map(&invited)).to eq [true, false, false]
      expect(response.body).to have_css("#year-so-far h2 a[href='#{rewind_path(2026)}']")

      other = FactoryBot.create(:user, plan: 'PRO Monthly PayHere')
      5.times { |days| write(other, 'A day', Date.new(2026, 6, 1) + days) }
      sign_in other
      expect(invited.call(24)).to be(true)
    end

    it "doesn't invite a look back on a year with only a few entries" do
      sign_in pro
      4.times { |days| write(pro, 'A day', Date.new(2026, 6, 1) + days) }
      travel_to(Time.zone.local(2026, 12, 20, 18)) { get :today }
      expect(response.body).not_to have_css('#year-rewind')
    end

    it "says when a past entry's photo couldn't be saved" do
      sign_in pro
      write(pro, 'One year back', today.prev_year(1)).update_columns(image_error: 'It was too large.')
      get :today
      expect(response.body).to have_css('article [role=alert]', text: 'It was too large.')
    end

    it 'shows every entry written on this day in earlier years, however far back' do
      sign_in pro
      write(pro, 'One year back', today.prev_year(1))
      write(pro, 'Five years back', today.prev_year(5))
      write(pro, 'Nine years back', today.prev_year(9))
      write(pro, 'Same year, other day', today - 40)
      write(pro, 'Last year, a day off', today.prev_year(1) + 1)
      get :today
      body = response.body

      expect(body.index('One year back')).to be < body.index('Five years back')
      expect(body.index('Five years back')).to be < body.index('Nine years back')
      expect(body).to have_css('h2', text: 'On This Day')
      expect(headings).to eq(['1 year', '5 years', '9 years'].map { |past| "#{past} ago • #{today.prev_year(past.to_i).strftime('%B %Y')}" })
      expect(body).not_to have_content('On this day 1 year ago')
      expect(body).not_to have_content('Same year, other day')
      expect(body).not_to have_content('Last year, a day off')
    end

    it 'shows one past entry under Rewind when nothing was written on this day' do
      sign_in pro
      past = write(pro, 'Last year, a day off', today.prev_year(1) + 1)
      write(pro, 'What I wrote today', today)
      get :today

      expect(response.body).to have_css('#look-back', text: 'Rewind')
      expect(response.body).not_to have_css('h2', text: 'On This Day')
      expect(response.body).to have_css("#entry-#{past.id}", text: 'Last year, a day off')
      expect(headings.sole).to end_with("ago • #{past.date.strftime('%B %Y')}")
    end

    it 'shows no Rewind entry when there are entries from this day, or no past ones yet' do
      sign_in pro
      write(pro, 'What I wrote today', today)
      get :today
      expect(headings).to be_empty
      expect(response.body).to have_content('This is where your past entries come back to you.')

      write(pro, 'One year back', today.prev_year(1))
      get :today
      expect(response.body).not_to have_css('#look-back', text: 'Rewind')
      expect(response.body).to have_css('h2', text: 'On This Day')
    end

    it 'keeps the same Rewind entry for the day, working it out once' do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      sign_in pro
      past = write(pro, 'Last year, a day off', today.prev_year(1) + 1)
      write(pro, 'Another old one', today.prev_year(2) + 3)
      expect_any_instance_of(Api::Throwback).to receive(:entry).once.and_return(past)

      2.times do
        get :today
        expect(response.body).to include('Last year, a day off')
        expect(response.body).not_to include('Another old one')
      end
    end

    it 'picks again when the kept entry has been deleted' do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      pro.update!(way_back_past_entries: false) # the past year's entry comes first, whatever the account's id
      sign_in pro
      past = write(pro, 'Last year, a day off', today.prev_year(1) + 1)
      write(pro, 'Another old one', today.prev_year(2) + 3)

      get :today
      expect(response.body).to include('Last year, a day off')
      past.destroy
      get :today
      expect(response.body).to include('Another old one')
    end

    it 'shows no Rewind entry to a free account' do
      sign_in user
      get :today
      expect(response.body).not_to have_css('#look-back', text: 'Rewind')
      expect(headings).to be_empty
    end

    it 'keeps entries from this day in earlier years for PRO accounts only' do
      sign_in user
      write(user, 'One year back', today.prev_year(1))
      get :today

      expect(response.body).not_to have_content('One year back')
    end

    it 'shows the year so far beside today, with day links that open in the same tab' do
      sign_in user
      get :today
      page = Nokogiri::HTML(response.body)

      expect(page.css('h1, h2').map { |heading| heading.text.squish }).to include(today.strftime('%B'), "#{today.year} Rewind")
      day_links = page.css('.contribution-graph a.day')
      expect(day_links).not_to be_empty
      expect(day_links.map { |link| link['target'] }.compact).to be_empty
    end

    it 'should show a CTA to logged in users without entries' do
      sign_in user
      user.plan = 'PRO PayHere Monthly'
      user.save
      expect { delete :destroy, params: { id: entry.id } }.to change { Entry.count }.by(-1)
      get :today
      expect(response.status).to eq 200
      expect(response.body).to have_content("One sentence is plenty")
    end
  end

  describe 'photos' do
    def photo_entry(owner, date)
      entry = FactoryBot.create(:entry, user: owner, body: 'A day with a photo', date: date)
      entry.update_columns(image: 'photo.jpg')
      entry
    end

    it 'shows a grid of photos, each linking to its entry, without entry text' do
      sign_in paid_user
      newer = photo_entry(paid_user, Date.new(2026, 3, 2))
      older = photo_entry(paid_user, Date.new(2026, 3, 1))
      FactoryBot.create(:entry, user: paid_user, body: 'No photo here', date: Date.new(2026, 3, 3))
      photo_entry(user, Date.new(2026, 3, 4))

      get :index, params: { group: 'photos' }
      links = Nokogiri::HTML(response.body).css('.s-photo-grid a.s-photo-grid__photo')

      expect(response.status).to eq 200
      expect(links.map { |link| link['href'] }).to eq(%w[/entries/2026/3/2 /entries/2026/3/1])
      expect(newer.date.day).to eq(2)
      expect(older.date.day).to eq(1)
      expect(links.map { |link| link['target'] }.compact).to be_empty
      expect(links.map { |link| link['rel'] }).to all(eq('tooltip'))
      expect(links.first['title']).to match(/\A(.+ ago|in .+|Today|Yesterday)\z/)
      expect(links.first.at_css('img')['src']).to include('/cdn-cgi/image/width=480,height=480,fit=cover,quality=80/https://')
      expect(response.body).not_to have_content('A day with a photo')
    end

    it 'says so when there are no photos yet' do
      sign_in paid_user
      get :index, params: { group: 'photos' }

      expect(response.status).to eq 200
      expect(response.body).to include('Photos you add to your entries show up here.')
    end

    # The years on the page and how many photos each has, then those sent with their photos.
    def years_shown
      page = Nokogiri::HTML(response.body)
      headings = page.css('.s-photo-year h2').map { |heading| heading.text.squish }
      sent = page.css('.s-photo-year').select { |year| year.at_css('a.s-photo-grid__photo') }
      [headings, sent.map { |year| year['id'] }]
    end

    it 'puts every photo under its year, with squares for the years that are not sent yet' do
      sign_in paid_user
      stub_const('EntriesController::PHOTOS_AT_ONCE', 2)
      [[2026, 1, 1], [2025, 12, 31], [2025, 1, 1], [2024, 2, 29], [2019, 7, 4], [2019, 7, 3]].each { |day| photo_entry(paid_user, Date.new(*day)) }
      photo_entry(user, Date.new(2020, 1, 1))
      headings = ['2026 1 photo', '2025 2 photos', '2024 1 photo', '2019 2 photos']

      get :index, params: { group: 'photos' }
      expect(years_shown).to eq([headings, %w[photos-2026 photos-2025]])
      page = Nokogiri::HTML(response.body)
      expect(page.css('#photos-2025 a').map { |link| link['href'] }).to eq(%w[/entries/2025/12/31 /entries/2025/1/1])
      expect(page.css('#photos-2019 a').map { |link| link['href'] }).to eq(%w[/entries/photos/2019#photos-2019])
      expect(page.css('#photos-2019 .s-photo-grid__photo').size).to eq(2)
      expect(page.css('#photos-2025 a').map { |link| link.text.squish }).to eq(['Dec 31, 2025', 'Jan 1, 2025'])
      expect(page.at_css('#photos-2019 a').text.squish).to eq('Photos from 2019')

      get :index, params: { group: 'photos', subgroup: '2024' }
      expect(years_shown).to eq([headings, %w[photos-2024 photos-2019]])

      get :index, params: { group: 'photos', subgroup: '2020' }
      expect(years_shown).to eq([headings, %w[photos-2026 photos-2025]])
    end
  end

  describe 'songs' do
    def song_entry(body, day = 1)
      entry = FactoryBot.create(:entry, user: paid_user, date: Date.new(2026, 3, day))
      # Not on create, where a song's address would be looked up at Spotify.
      entry.update_columns(body: body, songs: [{ 'spotify_id' => 'abc123', 'artists' => ['Artist'], 'title' => 'Title' }])
      entry
    end

    it 'shows the start of a long entry with the rest behind Read more' do
      sign_in paid_user
      song_entry("<p>#{'Windows down the whole way. ' * 20}</p><p>The very last line.</p>")

      get :spotify
      page = Nokogiri::HTML(response.body)
      blurb = page.at_css('p.s-journal-text').text

      expect(blurb.length).to be <= Entry::BLURB_LENGTH
      expect(blurb).to start_with('Windows down the whole way.').and end_with('...')
      expect(page.at_css('details > summary').text).to eq('Read more')
      expect(page.at_css('details').text).to include('The very last line.')
      expect(page.at_css('details')['open']).to be_nil
    end

    it 'lays an entry out as the Journal does, with its songs under the words' do
      sign_in paid_user
      song = song_entry('<p>Short and sweet.</p>')

      get :spotify
      page = Nokogiri::HTML(response.body)
      row = page.at_css("#entry-#{song.id}")

      expect(page.at_css('.s-journal-month').text).to eq('March 2026')
      expect(row.at_css('h3 .sr-only').text).to eq('Sunday, March 1, 2026')
      expect(row.at_css("a[href='#{edit_entry_path(song)}']")).to be_present
      expect(row.at_css('iframe')['src']).to include('open.spotify.com/embed')
      expect(row.to_html.index('Short and sweet.')).to be < row.to_html.index('<iframe')
    end

    it "leaves out a song's pasted address, but not words that link to one" do
      sign_in paid_user
      url = 'https://open.spotify.com/track/abc123'
      pasted = song_entry("<p>On repeat.</p><p><a href=\"#{url}\">#{url}</a></p>")
      linked = song_entry("<p>I love <a href=\"#{url}\">this one</a>.</p>", 2)
      only = song_entry("<p>#{url}</p>", 3)

      get :spotify
      page = Nokogiri::HTML(response.body)

      expect(page.at_css("#entry-#{pasted.id} .s-journal-text").inner_html.strip).to eq('<p>On repeat.</p>')
      expect(page.at_css("#entry-#{linked.id} .s-journal-text a[href='#{url}']").text).to eq('this one')
      expect(page.at_css("#entry-#{only.id} .s-journal-text")).to be_nil
      expect(page.at_css("#entry-#{only.id} iframe")).to be_present
    end

    it "keeps an album's address, which has no player" do
      sign_in paid_user
      song = song_entry("<p>https://open.spotify.com/track/abc123?si=1<br></p><p>From https://open.spotify.com/album/abc123</p>")

      get :spotify

      words = Nokogiri::HTML(response.body).at_css("#entry-#{song.id} .s-journal-text")
      expect(words.css('p').map { |line| line.text.strip }).to eq(['From https://open.spotify.com/album/abc123'])
    end

    it 'goes back to the first page from one past the last' do
      sign_in paid_user
      song_entry('<p>Short and sweet.</p>')

      get :spotify, params: { page: 2 }

      expect(response).to redirect_to(spotify_path)
    end

    it 'says how to add one when there are none' do
      sign_in paid_user

      get :spotify

      expect(Nokogiri::HTML(response.body).text).to include('Paste a Spotify song link into an entry')
    end

    it 'shows a short entry whole, with nothing to expand' do
      sign_in paid_user
      song_entry('<p>Short and sweet.</p>')

      get :spotify
      page = Nokogiri::HTML(response.body)

      expect(page.at_css('.s-journal-text').text).to eq('Short and sweet.')
      expect(page.at_css('details')).to be_nil
    end

    it 'shows a link as a link, not as Markdown' do
      sign_in paid_user
      song_entry('<p><a href="https://open.spotify.com/album/abc123?si=x&amp;utm_source=copy-link">A good song</a>, and it\'s <strong>loud</strong>.</p>')

      get :spotify
      page = Nokogiri::HTML(response.body)
      text = page.at_css('.s-journal-text')

      expect(text.text.squish).to eq("A good song, and it's loud.")
      expect(text.at_css('a')['href']).to eq('https://open.spotify.com/album/abc123?si=x&utm_source=copy-link')
      expect(page.at_css('details')).to be_nil
    end

    it 'keeps Markdown out of the start of a long entry too' do
      sign_in paid_user
      song_entry("<p><a href=\"https://open.spotify.com/album/abc123\">A good song</a> &amp; a drive. #{'Windows down the whole way. ' * 20}</p>")

      get :spotify
      page = Nokogiri::HTML(response.body)

      expect(page.at_css('p.s-journal-text').text).to start_with('A good song & a drive. Windows down')
      expect(page.at_css('details a')['href']).to eq('https://open.spotify.com/album/abc123')
    end

    it "shows an entry's words when its HTML can't be parsed" do
      sign_in paid_user
      song_entry("<p>Good <b #{Array.new(450) { |i| "a#{i}" }.join(' ')}>song</b> &lt;3</p>")

      get :spotify
      page = Nokogiri::HTML(response.body)

      expect(response.status).to eq 200
      expect(page.at_css(".s-journal-text").text.squish).to eq("Good song <3")
    end
  end
end
