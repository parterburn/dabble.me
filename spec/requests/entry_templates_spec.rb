require "rails_helper"

RSpec.describe "Entry templates on the web", type: :request do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  def templates = EntryTemplates.list(user.reload.app_settings_hash)

  it "asks for a sign-in" do
    get entry_templates_path
    expect(response).to redirect_to(new_user_session_path)
  end

  it "adds from the library, writes, edits, reorders and deletes templates" do
    sign_in user
    get entry_templates_path
    expect(response.body).to include("One-One-One", "Sahil Bloom", "Quadrinity Check-In")

    post add_entry_templates_path(key: "quad-check")
    expect(templates.map { |t| [t["name"], t["library"]] }).to eq([["Quadrinity Check-In", "quad-check"]])

    post entry_templates_path, params: { template_name: "Evening", body: "<p><b>Grateful for</b></p><p><br></p><p><i>Tomorrow</i></p>" }
    evening = templates.last
    expect(evening["runs"]).to eq([{ "text" => "Grateful for", "bold" => true }, { "text" => "\n\n" }, { "text" => "Tomorrow", "italic" => true }])

    get edit_entry_template_path(evening["id"])
    expect(response.body).to include("&lt;p&gt;&lt;b&gt;Grateful for&lt;/b&gt;&lt;/p&gt;&lt;p&gt;&lt;br&gt;&lt;/p&gt;")

    patch entry_template_path(evening["id"]), params: { template_name: "Evening check-in", body: "<p>Done</p>" }
    expect(templates.last).to include("name" => "Evening check-in", "runs" => [{ "text" => "Done" }])

    patch move_entry_template_path(evening["id"], direction: "up")
    expect(templates.map { |t| t["name"] }).to eq(["Evening check-in", "Quadrinity Check-In"])
    # The first is the one older app builds see.
    expect(user.reload.app_settings_hash["entry_template"]).to eq([{ "text" => "Done" }])

    patch reminder_entry_templates_path, params: { reminder_template_id: evening["id"] }
    expect(EntryTemplates.reminder_template(user.reload)["id"]).to eq(evening["id"])

    delete entry_template_path(evening["id"])
    expect(templates.map { |t| t["name"] }).to eq(["Quadrinity Check-In"])
    expect(EntryTemplates.reminder_template(user.reload)).to be_nil
  end

  it "refuses a template past the limits and keeps the one saved" do
    sign_in user
    post add_entry_templates_path(key: "one-one-one")
    saved = templates.first
    patch entry_template_path(saved["id"]), params: { template_name: "Long", body: "<p>#{'x' * 10_001}</p>" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("too long")
    expect(response.body).to include("x" * 100)
    expect(templates.first).to eq(saved)
    post entry_templates_path, params: { template_name: "Long", body: "<p>#{'x' * 10_001}</p>" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(templates.size).to eq(1)
  end

  it "keeps what was typed when the templates together would be too long" do
    sign_in user
    full = Array.new(6) { |i| { "id" => "t#{i}", "name" => "T", "runs" => [{ "text" => "y" * 8_300 }], "library" => nil } }
    user.update!(app_settings_hash: EntryTemplates.store({}, full))
    post entry_templates_path, params: { template_name: "Draft", body: "<p>#{'z' * 300}</p>" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("too long together", "z" * 300, "Draft")
    expect(templates.size).to eq(6)

    patch entry_template_path("t0"), params: { template_name: "Edited", body: "<p>#{'z' * 8_600}</p>" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("too long together", "z" * 200)
    expect(templates.first["name"]).to eq("T")
  end

  it "says so when a template went, or the list filled, after the page loaded" do
    sign_in user
    post add_entry_templates_path(key: "one-one-one")
    id = templates.first["id"]
    allow_any_instance_of(EntryTemplatesController).to receive(:find_template) { |c| c.instance_variable_set(:@template, { "id" => "gone" }) }
    patch entry_template_path(id), params: { template_name: "x", body: "<p>x</p>" }
    expect(flash[:alert]).to eq("That template is gone.")
    patch move_entry_template_path(id, direction: "up")
    expect(flash[:alert]).to eq("That template is gone.")

    user.update!(app_settings_hash: EntryTemplates.store({}, Array.new(20) { |i| { "id" => "t#{i}", "name" => "T", "runs" => [], "library" => nil } }))
    post add_entry_templates_path(key: "quad-check")
    expect(flash[:alert]).to include("up to 20")
    expect(templates.size).to eq(20)
  end

  it "offers templates on New Entry" do
    sign_in user
    post add_entry_templates_path(key: "one-one-one")
    get new_entry_path
    expect(response.body).to include("entry-template-picker", "One-One-One")
  end

  describe "the hint on Write" do
    def store(*list) = user.update!(app_settings_hash: EntryTemplates.store(user.reload.app_settings_hash, list))

    def hint
      get new_entry_path(day: "2026-03-04", prompt: "7")
      Nokogiri::HTML(response.body).at_css("#template-hint a")
    end

    { "PRO Monthly PayHere" => "or write your own", "Free" => "come with PRO" }.each do |plan, words|
      it "is there until a template is added or it's put away (#{plan})" do
        user.update!(plan: plan)
        sign_in user
        expect(hint["href"]).to match(/\?prompt=7&write_day=\d{4}-\d\d-\d\d\z/)
        expect(hint.text).to include(words)

        store({ "id" => "a", "name" => "One", "runs" => [{ "text" => "One" }], "library" => nil })
        # A Free account's are kept, but it can't use them.
        plan == "Free" ? expect(hint).to(be_present) : expect(hint).to(be_nil)
        store
        expect(hint).to be_present

        delete hint_entry_templates_path
        expect(response).to have_http_status(:no_content)
        expect(hint).to be_nil
      end
    end

    it "keeps the account's other settings when it's put away" do
      user.update!(app_settings_hash: { "widget_content" => "prompt" })
      sign_in user
      delete hint_entry_templates_path
      expect(user.reload.app_settings_hash).to eq("widget_content" => "prompt", "template_hint_dismissed" => true)
    end

    it "leads back to the same Write once there's a template" do
      sign_in user
      from = { write_day: "2026-03-04", prompt: "7" }
      write = new_entry_path(day: "2026-03-04", prompt: "7")
      get entry_templates_path(from)
      expect(Nokogiri::HTML(response.body).at_css("a[href='#{write}']").text).to include("Back to your entry")

      post add_entry_templates_path(key: "one-one-one", **from)
      expect(response).to redirect_to(write)

      get new_entry_template_path(from)
      expect(Nokogiri::HTML(response.body).at_css("#entry-template-form [name=write_day]")["value"]).to eq("2026-03-04")
      post entry_templates_path, params: { template_name: "Evening", body: "<p>Best part</p>", **from }
      expect(response).to redirect_to(write)
    end
  end

  describe "on a Free account" do
    let(:kept) { [{ "id" => "a", "name" => "Morning pages", "runs" => [{ "text" => "One" }], "library" => nil }] }

    before do
      user.update!(plan: "Free", app_settings_hash: EntryTemplates.store({ "reminder_template_id" => "a" }, kept))
      sign_in user
    end

    it "shows the library and says the ones they had are saved" do
      get entry_templates_path
      page = Capybara.string(response.body)
      expect(page).to have_css(".s-pro-card h2", text: "Your template is saved")
      expect(page).to have_no_text("Morning pages")
      expect(page).to have_text("Quadrinity Check-In")
      expect(page).to have_link("Add Quadrinity Check-In with PRO", href: subscribe_path)
      expect(page).to have_no_link("New template")
      expect(page).to have_no_css("form[action*='templates']")

      user.update!(app_settings_hash: {})
      get entry_templates_path
      expect(response.body).to include("Never start from a blank page")
    end

    it "changes nothing, and gives them back on PRO" do
      before = user.reload.app_settings_hash
      get new_entry_template_path
      expect(response).to redirect_to(entry_templates_path)
      expect(flash[:alert]).to include("Subscribe to PRO")
      get edit_entry_template_path("a")
      post add_entry_templates_path(key: "quad-check")
      post entry_templates_path, params: { template_name: "Evening", body: "<p>Hi</p>" }
      patch entry_template_path("a"), params: { template_name: "Evening", body: "<p>Hi</p>" }
      patch reminder_entry_templates_path, params: { reminder_template_id: "" }
      delete entry_template_path("a")
      expect(response).to redirect_to(entry_templates_path)
      expect(user.reload.app_settings_hash).to eq(before)
      expect(EntryTemplates.reminder_template(user)).to be_nil

      user.update!(plan: "PRO Monthly PayHere")
      expect(EntryTemplates.usable(user)).to eq(kept)
      expect(EntryTemplates.reminder_template(user)["name"]).to eq("Morning pages")
    end
  end

  it "keeps another account's templates out of reach" do
    other = FactoryBot.create(:user)
    other.update!(app_settings_hash: EntryTemplates.store({}, [{ "id" => "theirs", "name" => "Theirs", "runs" => [], "library" => nil }]))
    sign_in user
    patch entry_template_path("theirs"), params: { template_name: "Mine now", body: "" }
    expect(response).to redirect_to(entry_templates_path)
    expect(EntryTemplates.list(other.reload.app_settings_hash).first["name"]).to eq("Theirs")
  end
end
