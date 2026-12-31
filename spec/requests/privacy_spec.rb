require 'rails_helper'

RSpec.describe 'Privacy policy', type: :request do
  it 'says journal entries are encrypted in the database, with the keys kept separately, and that this is not end-to-end encryption' do
    get privacy_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Your journal entries are encrypted in the database, and the keys are kept separately from the database.')
    expect(response.body).to include('This is not end-to-end encryption: Dabble Me’s servers need to read your entries')
  end

  it "promises that nobody reads entries, and the terms agree" do
    get privacy_path
    expect(response.body).to include("I don't read your journal entries, not even for support or debugging. The only exception is if the law requires it.")

    get terms_path
    expect(response.body).to include("Nobody at Dabble reads them, not even for support or debugging. The only exception is if the law requires it.")
  end

  it "says photos are checked for known abuse images" do
    get privacy_path

    expect(response.body).to include("may automatically check them against lists of known child sexual abuse images")
  end
end
