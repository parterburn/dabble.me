require 'rails_helper'

RSpec.describe 'Privacy policy', type: :request do
  it 'says journal entries are encrypted in the database, with the keys kept separately, and that this is not end-to-end encryption' do
    get privacy_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('Your journal entries are encrypted in the database, and the keys are kept separately from the database.')
    expect(response.body).to include('This is not end-to-end encryption: our servers need to read your entries')
  end

  it "says a photo opens for anyone with its link, and that photos are checked for known abuse images" do
    get privacy_path

    expect(response.body).to include("Anyone who has a photo’s link can open that photo")
    expect(response.body).to include("may automatically check them against lists of known child sexual abuse images")
  end
end
