# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-08, SECU-06 — (ordre d'Axionyx du 28/11, lot C) : un jeton d'aperçu de borne
# refusé écrivait une ligne kiosk.preview_rejected à CHAQUE requête ; une lecture refusée rejouée par le client (rejeu
# des GET de app/frontend/lib/api.ts) en écrivait une deuxième, identique. Choix : dédoublonner côté serveur, comme le
# refus d'une session distante (REJECTION_AUDIT_EVERY) — exclure du rejeu toutes les lectures de /kiosk qui portent un
# jeton d'aperçu n'est pas possible par le chemin seul (le jeton est un en-tête, sur les mêmes routes que la vraie borne,
# dont le rejeu doit rester). La 1re ligne est toujours écrite ; la même (jeton, motif, chemin) n'est réécrite qu'après
# une minute ; un autre jeton, un autre motif ou un autre chemin écrit sa propre ligne ; le jeton n'est jamais gardé
# en clair (empreinte HMAC en mémoire de limitation seulement) ; chaque refus reste dans le journal Rails, sans jeton.
RSpec.describe "Aperçu de borne : refus journalisé une fois par jeton, motif et chemin (ADM-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:acme_hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:acme_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }

  def rejections = ActsAsTenant.without_tenant { AuditEvent.where(action: "kiosk.preview_rejected").count }
  def headers(token) = { "Accept" => "application/json", KioskApp::BaseController::PREVIEW_HEADER => token }
  def forged = "#{KioskPreview.issue(tenant: acme, site: acme_hq, visitor_type: acme_type).first}x#{SecureRandom.hex(3)}" # jetons distincts

  it "une lecture refusée rejouée (même jeton, même chemin) n'écrit qu'une ligne ; la 1re est toujours écrite" do
    token = forged
    expect do
      get "/kiosk/state", headers: headers(token)
      get "/kiosk/state", headers: headers(token) # rejeu de la lecture par le client
    end.to change { rejections }.by(1)
    expect(response).to have_http_status(:not_found) # le refus lui-même ne change pas
  end

  it "un autre jeton ou un autre chemin écrit sa ligne ; le même refus est réécrit après une minute" do
    token = forged
    get "/kiosk/state", headers: headers(token)
    expect { get "/kiosk/state", headers: headers(forged) }.to change { rejections }.by(1)
    expect { get "/kiosk/theme", headers: headers(token) }.to change { rejections }.by(1)
    travel(61.seconds) { expect { get "/kiosk/state", headers: headers(token) }.to change { rejections }.by(1) }
    expect(ActsAsTenant.without_tenant { AuditEvent.where(action: "kiosk.preview_rejected").map(&:after).join }).not_to include(token.first(20))
  end
end
