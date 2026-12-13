# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16, KIO-03
# Relecture de sécurité finale du 27/11 (MEDIUM 1) : une visite approuvée puis repassée « à approuver » (hôte ou date
# changés) gardait un QR d'arrivée valable ; la borne enregistrait l'arrivée avant la nouvelle décision (le poste
# d'accueil, lui, la refusait depuis bf6f0aa9). La borne la refuse aussi, et le refus est journalisé.
RSpec.describe "Kiosque : QR d'une visite en attente d'approbation" do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }

  it "refuse l'arrivée par QR tant que la visite attend une nouvelle approbation" do
    participation = with_tenant(acme) do
      visit = create(:visit, site: site, scheduled_at: Time.current, status: VisitApproval::STATUS)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: "Reapprouver"))
    end
    token = with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") }
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
    expect(response.status).to be_between(400, 499)
    expect(with_tenant(acme) { [ CheckIn.count, participation.reload.status ] }).to eq([ 0, "expected" ])
    reasons = with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").map { |e| e.after_data["reason"] } }
    expect(reasons).to include("pending_approval")
  end
end
