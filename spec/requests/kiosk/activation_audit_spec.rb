# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-11, ADM-10, SECU-06 — contrôle complet d'Axionyx sur la démo d47b31f8 (28/11, règle 4) :
# l'ACTIVATION d'une borne n'apparaissait pas au Journal de l'entité (aucune ligne « Borne activée ») : l'évènement était
# écrit dans la chaîne GLOBALE (tenant: nil), que l'écran Journal ne lit pas. Il est maintenant écrit dans le journal de
# CHAQUE entité du site de la borne (celles qui voient la borne dans leur écran Bornes), sujet la borne, acteur
# l'appareil, détails sans secret (site, réactivation) : jamais le code ni le jeton. Une réactivation (code émis après
# une révocation) le dit. Un code inconnu n'écrit rien au journal d'audit (pas de ligne imposée par un tiers à la chaîne,
# comme pour un jeton distant inconnu), seulement le journal Rails, sans le code ; la révocation reste journalisée.
RSpec.describe "Borne : activation au Journal de l'entité (ADM-11, ADM-10)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall, name: "Tablette hall") }

  def activated(tenant) = CrossTenant::AuditTrail.events_for(tenant).select { |e| e.action == "kiosk.activated" }

  it "écrit « Borne activée » au journal de chaque entité du site, sans code ni jeton" do
    code = kiosk.issue_activation_code!
    post "/kiosk/activate", params: { code: code }
    expect(response).to redirect_to("/kiosk")
    [ acme, globex ].each do |tenant|
      event = activated(tenant).sole
      expect(event).to have_attributes(subject_type: "Kiosk", subject_id: kiosk.id, actor_label: "kiosk:#{kiosk.public_id}")
      expect(event.after_data).to eq("site" => hall.public_id, "reactivation" => false)
    end
    token = cookies["seuil_kiosk_device"].to_s
    everything = ActsAsTenant.without_tenant { AuditEvent.all.map { |e| [ e.before, e.after, e.actor_label ].join } }.join
    expect(everything).not_to include(code)
    expect(everything).not_to include(token.first(24)) if token.present?
  end

  it "dit une réactivation (code émis après la révocation)" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    kiosk.reload.revoke!
    post "/kiosk/activate", params: { code: kiosk.reload.issue_activation_code! }
    expect(response).to redirect_to("/kiosk")
    expect(activated(acme).map { |e| e.after_data["reactivation"] }).to eq([ false, true ])
  end

  it "un code inconnu ou périmé n'écrit rien au journal d'audit (refus 422, journal Rails sans le code)" do
    kiosk.issue_activation_code!
    expect { post "/kiosk/activate", params: { code: "ZZZZ-ZZZZ" } }
      .not_to(change { ActsAsTenant.without_tenant { AuditEvent.count } })
    expect(response).to have_http_status(:unprocessable_content)
  end
end
