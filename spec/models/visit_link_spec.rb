# frozen_string_literal: true

require "rails_helper"

RSpec.describe VisitLink do
  let(:acme) { create(:tenant, :acme) }
  let(:visit) { with_tenant(acme) { create(:visit) } }

  it "émet un jeton signé, consommable un nombre limité de fois, expirable et révocable (SECU-09)" do
    link, token = with_tenant(acme) { described_class.issue!(visit: visit, purpose: "sign", uses: 2) }
    expect(token).not_to include(link.token_digest)
    expect(described_class.redeem(token)).to eq(link)
    expect(described_class.redeem("#{token}x")).to be_nil

    with_tenant(acme) { link.consume! }
    expect(described_class.redeem(token)).to eq(link)
    with_tenant(acme) { link.consume! }
    expect(described_class.redeem(token)).to be_nil
    with_tenant(acme) { expect { link.consume! }.to raise_error(ActiveRecord::RecordInvalid) }
  end

  it "n'accepte plus un lien expiré ni révoqué" do
    link, token = with_tenant(acme) { described_class.issue!(visit: visit, purpose: "cancel", ttl: 1.hour) }
    travel_to(2.hours.from_now) { expect(described_class.redeem(token)).to be_nil }
    with_tenant(acme) { link.revoke! }
    expect(described_class.redeem(token)).to be_nil
  end

  it "retrouve l'entité du lien sans tenant courant (le tenant n'est connu qu'après)" do
    _, token = with_tenant(acme) { described_class.issue!(visit: visit, purpose: "questionnaire") }
    expect(ActsAsTenant.current_tenant).to be_nil
    expect(described_class.redeem(token).tenant).to eq(acme)
  end
end
