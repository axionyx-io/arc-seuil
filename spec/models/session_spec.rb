# frozen_string_literal: true

require "rails_helper"

RSpec.describe Session do
  it "ouvre une session dont seule l'empreinte du jeton est stockée, puis expire" do
    user = create(:user)
    session, token = described_class.open!(user, ip: "127.0.0.1", user_agent: "RSpec")
    expect(session.token_digest).to eq(described_class.digest_token(token))
    expect(described_class.authenticate(token)).to eq(session)
    travel_to(Session::TTL.from_now + 1.minute) do
      expect(described_class.authenticate(token)).to be_nil
      expect(session).to be_expired
    end
  end
end
