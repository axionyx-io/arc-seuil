# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApiToken do
  let(:acme) { create(:tenant, :acme) }

  it "émet un jeton d'entité montré une seule fois, révocable et expirable (ADR-0020)" do
    record, token = with_tenant(acme) { described_class.issue!(tenant: acme, name: "Intranet", scopes: %w[read]) }
    expect(token).to start_with("seuil_")
    expect(record.token_digest).to eq(described_class.digest_token(token))
    expect(CrossTenant::Authentication.api_token(token)).to eq(record)
    expect(record).to be_scope("read")
    expect(record).not_to be_scope("write")
    with_tenant(acme) { record.revoke! }
    expect(CrossTenant::Authentication.api_token(token)).to be_nil
  end

  it "refuse des portées inconnues" do
    with_tenant(acme) do
      expect(build(:api_token, scopes: %w[admin])).not_to be_valid
      expect(build(:api_token, scopes: [])).not_to be_valid
    end
  end
end
