# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ACC-01 (WCAG 3.3.1), V2-17. Revue de code de ba07fed1 (lot après livraison, Axionyx 09/12 09h26) :
# ap-m1 — une clé de zone ou un id de bloc vide (requête fabriquée) répondait 500 (MissingInterpolationArgument) ;
# ap-m2 — aucun plafond sur details (une phrase par id inconnu, toutes jointes à l'écran) ;
# ap-m3 — le refus n'était prouvé qu'avec un problème simulé : ici le CHEMIN RÉEL du modèle, plusieurs codes.
RSpec.describe "Mise en page refusée : phrases du serveur (ap-m1, ap-m2, ap-m3)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def draft = (get("/app/admin/kiosk_layout", params: { site: site.public_id }) && response.parsed_body["document"])

  def save(document)
    patch "/app/admin/kiosk_layout", params: { site: site.public_id, document: document, lock_version: nil }.to_json,
                                     headers: { "CONTENT_TYPE" => "application/json" }
  end

  it "plusieurs problèmes réels : chaque code avec sa phrase, rien d'écrit (ap-m3)" do
    document = draft.deep_dup
    document["orientations"]["portrait"]["zones"]["main"] -= [ "actions" ]
    document["orientations"]["landscape"]["zones"]["main"] = Array(document["orientations"]["landscape"]["zones"]["main"]) + [ "fantome" ]
    save(document)
    expect(response).to have_http_status(:unprocessable_content)
    body = response.parsed_body
    expect(body["problems"]).to include("missing_required:portrait:actions", "unknown_block:landscape:fantome")
    expect(body["details"]).to include("Bloc obligatoire absent en portrait : actions.", "Bloc inconnu placé en landscape (fantome).")
    expect(body["details"].size).to eq(body["problems"].uniq.size)
    expect(with_tenant(acme) { KioskLayout.count }).to eq(0)
  end

  it "id de bloc et clé de zone VIDES : 422 avec une phrase, jamais 500 (ap-m1)" do
    document = draft.deep_dup
    zones = document["orientations"]["landscape"]["zones"]
    zones["main"] = Array(zones["main"]) + [ "" ]
    zones[""] = []
    save(document)
    expect(response).to have_http_status(:unprocessable_content)
    body = response.parsed_body
    expect(body["problems"]).to include("unknown_block:landscape:", "zone:landscape:")
    expect(body["details"]).to include("Bloc inconnu placé en landscape ().", "Zone inconnue ou invalide en landscape ().")
    expect(body["details"].join(" ")).not_to include("%{")
  end

  it "code sans ses arguments (missing_required seul, zone_full incomplet) : la phrase générale, jamais « %{a} » (ap-m1)" do
    expect(KioskParts::Appearance.message("missing_required")).to eq("Mise en page invalide (missing_required).")
    expect(KioskParts::Appearance.message("zone_full:landscape:")).to eq("Mise en page invalide (zone_full:landscape:).")
    expect(KioskParts::Appearance.message("text_length:intro:280")).to eq("Texte trop long sur le bloc intro (au plus 280 caractères).")
  end

  it "des centaines d'ids inconnus : au plus 5 phrases distinctes, puis combien il en reste (ap-m2)" do
    document = draft.deep_dup
    zones = document["orientations"]["landscape"]["zones"]
    zones["main"] = Array(zones["main"]) + Array.new(300) { |i| "x#{i}" }
    save(document)
    expect(response).to have_http_status(:unprocessable_content)
    body = response.parsed_body
    count = body["problems"].uniq.size
    expect(count).to be > 300
    expect(body["details"].size).to eq(6)
    expect(body["details"].last).to eq("Et #{count - 5} autres problèmes.")
  end
end
