# frozen_string_literal: true

require "rails_helper"

# What the iPhone app needs to write and read offline: a save sent twice counts once, an edit
# can't cover words added since, and the last month comes in one request.
RSpec.describe "iOS app API, offline (/api/v1/entries)", type: :request do
  include ActiveJob::TestHelper

  let(:pro_user) { create(:user, plan: "PRO Monthly") }
  let(:other_user) { create(:user, plan: "PRO Monthly") }
  let(:key) { SecureRandom.uuid }

  def auth(user)
    token = Doorkeeper::AccessToken.create!(application: MobileApp.ensure_application!, resource_owner_id: user.id, scopes: MobileApp::SCOPE)
    { "Authorization" => "Bearer #{token.plaintext_token}" }
  end

  def json
    JSON.parse(response.body)
  end

  def doc(*texts)
    texts.map { |text| { type: "paragraph", runs: [{ text: text }] } }
  end

  def write(text, user: pro_user, date: "2026-01-02", **more)
    post "/api/v1/entries", params: { date: date, document: doc(text), **more }, headers: auth(user), as: :json
  end

  def edit(entry, text, user: pro_user, **more)
    patch "/api/v1/entries/#{entry.id}", params: { document: doc(text), **more }, headers: auth(user), as: :json
  end

  describe "client_key on create" do
    it "adds the entry once however often it's sent" do
      write("On the train", client_key: key)
      expect(response).to have_http_status(:created)
      id = json["entry"]["id"]

      write("On the train", client_key: key.upcase)
      expect(response).to have_http_status(:ok)
      expect(json).to include("repeated" => true, "merged" => false)
      expect(json["entry"]["id"]).to eq(id)
      expect(pro_user.entries.sole.body.scan("On the train").size).to eq(1)
    end

    it "still adds a second save with its own key to the day" do
      write("Morning", client_key: key)
      write("Evening", client_key: SecureRandom.uuid)
      expect(json["merged"]).to be(true)
      expect(pro_user.entries.sole.body).to include("Morning", "Evening")
    end

    it "keeps each person's keys apart" do
      write("Mine", client_key: key)
      write("Theirs", user: other_user, client_key: key)
      expect(response).to have_http_status(:created)
      expect(other_user.entries.sole.body).to include("Theirs")
    end

    it "doesn't bring back an entry deleted since" do
      write("Gone soon", client_key: key)
      pro_user.entries.sole.destroy
      write("Gone soon", client_key: key)
      expect(response).to have_http_status(:gone)
      expect(json["error"]).to eq("already_saved")
      expect(pro_user.entries.count).to eq(0)
    end

    it "refuses a key that isn't a UUID" do
      write("Hello", client_key: "1' OR 1=1")
      expect(response).to have_http_status(:unprocessable_content)
      expect(pro_user.entries.count).to eq(0)
    end

    it "doesn't use up the key on a save that failed" do
      post "/api/v1/entries", params: { date: "2026-01-02", document: [], client_key: key }, headers: auth(pro_user), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(EntrySubmission.count).to eq(0)

      write("Now with words", client_key: key)
      expect(response).to have_http_status(:created)
    end

    it "asks to try again when the day got an entry at the same moment" do
      allow_any_instance_of(Mcp::EntryCreator).to receive(:create).and_raise(ActiveRecord::RecordNotUnique, "day")
      write("Close call", client_key: key)
      expect(response).to have_http_status(:conflict)
      expect(json["error"]).to eq("try_again")
      expect(EntrySubmission.count).to eq(0)
    end

    it "processes its photo once" do
      photo = "#{Mcp::PresignedImageUpload.key_prefix_for(pro_user)}x.jpg"
      expect do
        2.times { write("With a photo", client_key: key, uploaded_image_keys: [photo]) }
      end.to have_enqueued_job(ProcessEntryImageJob).once
    end

    it "goes with the account" do
      EntrySubmission.create!(user: pro_user, client_key: key)
      expect { pro_user.destroy }.to change(EntrySubmission, :count).by(-1)
    end
  end

  describe "editing" do
    let(:entry) { create(:entry, user: pro_user, date: Time.zone.local(2026, 1, 2), body: "<p>First</p>") }

    def version
      get "/api/v1/entries/#{entry.id}", headers: auth(pro_user)
      json["entry"]["body_version"]
    end

    it "saves over the words it started from" do
      edit(entry, "Second", base_version: version, client_key: key)
      expect(response).to have_http_status(:ok)
      expect(entry.reload.body).to include("Second")
    end

    it "saves nothing over words added since" do
      base = version
      entry.update!(body: "<p>First</p><hr><p>By email</p>")
      edit(entry, "Second", base_version: base, client_key: key)
      expect(response).to have_http_status(:conflict)
      expect(json["error"]).to eq("changed")
      expect(entry.reload.body).to include("By email")
      expect(EntrySubmission.count).to eq(0)
    end

    it "answers a repeated edit without undoing what came after it" do
      base = version
      edit(entry, "Second", base_version: base, client_key: key)
      entry.reload.update!(body: "<p>Third</p>")
      edit(entry, "Second", base_version: base, client_key: key)
      expect(response).to have_http_status(:ok)
      expect(json["repeated"]).to be(true)
      expect(entry.reload.body).to include("Third")
    end

    it "doesn't merge away words added since" do
      base = version
      entry.update!(body: "<p>First</p><hr><p>By email</p>")
      create(:entry, user: pro_user, date: Time.zone.local(2026, 1, 5), body: "<p>Other day</p>")
      edit(entry, "Second", base_version: base, date: "2026-01-05", merge: true)
      expect(response).to have_http_status(:conflict)
      expect(entry.reload.body).to include("By email")
      expect(pro_user.entries.count).to eq(2)
    end

    it "answers a repeated merge with the entry that was kept" do
      other = create(:entry, user: pro_user, date: Time.zone.local(2026, 1, 5), body: "<p>Other day</p>")
      edit(entry, "Second", date: "2026-01-05", merge: true, client_key: key)
      expect(response).to have_http_status(:ok)
      expect(json["entry"]["id"]).to eq(other.id)

      edit(entry, "Second", date: "2026-01-05", merge: true, client_key: key)
      expect(response).to have_http_status(:ok)
      expect(json["repeated"]).to be(true)
      expect(json["entry"]["id"]).to eq(other.id)
      expect(other.reload.body.scan("Second").size).to eq(1)
    end

    it "keeps words that land on the other day while the merge is saving" do
      other = create(:entry, user: pro_user, date: Time.zone.local(2026, 1, 5), body: "<p>Other day</p>")
      allow_any_instance_of(Api::V1::EntriesController).to receive(:render_changed_since_base).and_wrap_original do |original, *args|
        original.call(*args)
        other.update!(body: "<p>Other day</p><hr><p>By email</p>")
      end

      edit(entry, "Second", date: "2026-01-05", merge: true)
      expect(response).to have_http_status(:ok)
      expect(other.reload.body).to include("By email")
      expect(other.body).to include("Second")
    end

    it "leaves both entries alone when a photo starts on its way to the moved one while the merge is saving" do
      other = create(:entry, user: pro_user, date: Time.zone.local(2026, 1, 5), body: "<p>Other day</p>")
      allow_any_instance_of(Api::V1::EntriesController).to receive(:render_changed_since_base).and_wrap_original do |original, *args|
        original.call(*args)
        Entry.find(entry.id).update!(uploading_image: true)
      end

      edit(entry, "Second", date: "2026-01-05", merge: true, client_key: key)
      expect(response).to have_http_status(:unprocessable_content)
      expect(other.reload.body).to eq("<p>Other day</p>")
      expect(Entry.exists?(entry.id)).to be(true)
      expect(EntrySubmission.exists?(client_key: key)).to be(false)
    end

    it "works as before for builds that send neither" do
      edit(entry, "Second")
      expect(response).to have_http_status(:ok)
      expect(entry.reload.body).to include("Second")
    end

    it "doesn't touch someone else's entry" do
      edit(entry, "Mine now", user: other_user, client_key: key)
      expect(response).to have_http_status(:not_found)
      expect(entry.reload.body).to include("First")
    end
  end

  describe "GET /api/v1/entries/recent" do
    it "has the last month in full, each with its neighbours" do
      today = Api::OnThisDay.today_for(pro_user)
      older, edge, newest = [40, 31, 1].map do |ago|
        create(:entry, user: pro_user, date: (today - ago).in_time_zone, body: "<p>#{ago} days ago</p>")
      end
      create(:entry, user: other_user, date: today.in_time_zone, body: "<p>Private</p>")

      get "/api/v1/entries/recent", headers: auth(pro_user)
      expect(response).to have_http_status(:ok)
      expect(json["since"]).to eq((today - 31).iso8601)
      expect(json["entries"].pluck("id")).to eq([newest.id, edge.id])
      listed = json["entries"]
      listed.each do |entry|
        get "/api/v1/entries/#{entry['id']}", headers: auth(pro_user)
        expect(entry).to eq(json["entry"])
      end
      expect(listed.last["previous_entry"]["id"]).to eq(older.id)
    end

    it "needs a sign-in" do
      get "/api/v1/entries/recent"
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
