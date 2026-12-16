require "rails_helper"

RSpec.describe "Client address behind the proxies" do
  def env_for(headers)
    Rack::MockRequest.env_for("/users/sign_in", { "REMOTE_ADDR" => "10.0.0.5" }.merge(headers))
  end

  let(:headers) do
    { "HTTP_X_FORWARDED_FOR" => "203.0.113.9, 10.0.0.4", "HTTP_FORWARDED" => "for=198.51.100.77" }
  end

  it "reads only X-Forwarded-For" do
    expect(Rack::Request.forwarded_priority).to eq([:x_forwarded])
  end

  it "gives Rack::Attack the X-Forwarded-For address" do
    expect(Rack::Attack::Request.new(env_for(headers)).ip).to eq("203.0.113.9")
  end

  it "gives Rails the X-Forwarded-For address" do
    expect(ActionDispatch::Request.new(env_for(headers)).remote_ip).to eq("203.0.113.9")
  end

  it "still uses REMOTE_ADDR without X-Forwarded-For" do
    env = Rack::MockRequest.env_for("/", "REMOTE_ADDR" => "203.0.113.50", "HTTP_FORWARDED" => "for=198.51.100.77")
    expect(Rack::Attack::Request.new(env).ip).to eq("203.0.113.50")
  end
end
