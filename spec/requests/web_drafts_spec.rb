# frozen_string_literal: true

require "rails_helper"

# The server's part in keeping unsaved writing in the browser (drafts.js).
RSpec.describe "Drafts on the web", type: :request do
  let(:user) { FactoryBot.create(:user, plan: "PRO Monthly PayHere") }
  let(:entry) { FactoryBot.create(:entry, user: user, date: 3.days.ago) }

  def form
    Nokogiri::HTML(response.body).at_css("form[data-draft-key]")
  end

  def saved_marker
    follow_redirect!
    Nokogiri::HTML(response.body).at_css("meta[name='entry-saved']")
  end

  before { sign_in user }

  it "gives each writer a key of their own, the same every time" do
    get new_entry_path
    expect(form["data-draft"]).to eq "new"
    expect(Base64.strict_decode64(form["data-draft-key"]).bytesize).to eq 32
    expect(form["data-draft-key"]).to eq DraftKey.for(User.find(user.id))
    expect(form["data-draft-key"]).not_to eq DraftKey.for(FactoryBot.create(:user))

    get edit_entry_path(entry)
    expect(form["data-draft"]).to eq "entry-#{entry.id}"
  end

  it "says when an entry was saved, so its draft can go" do
    day = Date.current.strftime("%B %-d, %Y")
    2.times do # a new entry, then one that joins it
      post entries_path, params: { entry: { date: day, entry: "<p>Hello</p>" } }
      expect(saved_marker).to be_present
    end

    patch entry_path(entry), params: { entry: { date: entry.date_format_short, entry: "<p>Changed</p>" } }
    expect(saved_marker).to be_present
    get today_path
    expect(response.body).not_to include("entry-saved")

    post today_entry_path, params: { body: "Plain words" }
    expect(saved_marker).to be_present
    post today_entry_path, params: { body: " " }
    expect(saved_marker).to be_nil
  end

  it "has the browser delete drafts at sign-out" do
    ours = { "Sec-Fetch-Site" => "same-origin" }
    delete destroy_user_session_path, headers: { "Sec-Fetch-Site" => "cross-site" }
    expect(response.headers["Clear-Site-Data"]).to be_nil

    sign_in user
    delete destroy_user_session_path, headers: ours
    expect(response.headers["Clear-Site-Data"]).to eq '"storage"'

    delete destroy_user_session_path, headers: ours # the session had already ended
    expect(response.headers["Clear-Site-Data"]).to eq '"storage"'
  end

  it "offers no draft of an edit to a Free account, which can't save one" do
    user.update!(plan: "Free")
    get edit_entry_path(entry)
    expect(form).to be_nil
  end
end
