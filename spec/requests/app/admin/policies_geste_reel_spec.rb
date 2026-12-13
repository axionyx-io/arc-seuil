# frozen_string_literal: true

# Exigences couvertes : ADM-07, KIO-05, V2 point 15. Contrôle à l'écran du 02/12 :
# M1 versions listées pour la comparaison, M2 version remplacée en lecture seule (aucune v n+1 née d'un texte périmé),
# mineur : refus d'un FR vide en clair, jamais « Body doc i18n n'est pas valide ».
require "rails_helper"

RSpec.describe "Back-office : règlements, geste réel du 02/12", :roles do
  let(:acme) { create(:tenant, :acme) }

  let!(:versions) do
    with_tenant(acme) do
      v1 = create(:policy, kind: "internal", version: 1, active: false, body_i18n: { "fr" => "Casque" })
      create(:signature, policy: v1)
      v2 = create(:policy, kind: "internal", version: 2, active: true, body_i18n: { "fr" => "Gilet" })
      [ v1, v2 ]
    end
  end

  before { map_groups!(acme) }

  def doc(*blocks) = { "type" => "doc", "content" => blocks }
  def para(text) = { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text } ] }

  it "M1/M2 : une version remplacée le dit, liste les versions et désigne la version en vigueur" do
    sign_in("b.keller")
    get "/app/admin/policies/#{versions.first.public_id}"
    policy = response.parsed_body["policy"]
    expect(policy).to include("superseded" => true, "latest" => { "public_id" => versions.last.public_id, "version" => 2, "active" => true }, "in_force" => true)
    expect(policy["versions"].map { |v| [ v["version"], v["active"], v["signatures_count"] ] }).to eq([ [ 2, true, 0 ], [ 1, false, 1 ] ])
    get "/app/admin/policies/#{versions.last.public_id}"
    expect(response.parsed_body.dig("policy", "superseded")).to be(false)
  end

  it "M2 : modifier ou activer une version remplacée est refusé (409) et ne crée aucune version" do
    sign_in("b.keller")
    patch "/app/admin/policies/#{versions.first.public_id}", params: { policy: { body_doc: { fr: doc(para("Ancien texte retouché")) }.to_json } }
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body["details"].first).to include("remplacée par la n°2")
    patch "/app/admin/policies/#{versions.first.public_id}", params: { policy: { active: "true" } }
    expect(response).to have_http_status(:conflict)
    expect(with_tenant(acme) { [ Policy.where(kind: "internal").count, versions.first.reload.active, versions.last.reload.active ] }).to eq([ 2, false, true ])
  end

  it "N5 : remettre en vigueur une ancienne version crée une NOUVELLE version avec son contenu ; l'ancienne reste intacte" do
    sign_in("b.keller")
    v1_sha = with_tenant(acme) { versions.first.content_sha256("fr") }
    post "/app/admin/policies/#{versions.first.public_id}/restore", params: { working: versions.last.public_id }
    expect(response).to have_http_status(:ok)
    restored = response.parsed_body["policy"]
    expect(restored).to include("version" => 3, "active" => true, "superseded" => false, "in_force" => true)
    with_tenant(acme) do
      v3 = Policy.find_by!(public_id: restored["public_id"])
      expect(v3.body("fr")).to eq("Casque")
      expect(versions.first.reload).to have_attributes(active: false, version: 1)
      expect(versions.first.content_sha256("fr")).to eq(v1_sha) # signée : intacte
      expect(versions.last.reload.active).to be(false)
      expect(AuditEvent.where(action: "policy.created").order(:id).last.after_data).to include("restored_from" => 1)
    end
  end

  it "mineur : « remplacée » se juge à l'état : la version EN VIGUEUR reste modifiable même si une plus récente inactive existe" do
    with_tenant(acme) { create(:policy, kind: "internal", version: 3, active: false, body_i18n: { "fr" => "Brouillon" }) }
    sign_in("b.keller")
    get "/app/admin/policies/#{versions.last.public_id}"
    expect(response.parsed_body.dig("policy", "superseded")).to be(false)
    patch "/app/admin/policies/#{versions.last.public_id}", params: { policy: { body_doc: { fr: doc(para("Gilet et casque")) }.to_json } }
    expect(response.parsed_body.dig("policy", "version")).to eq(4)
  end

  it "mineur : un FR vide est refusé par une phrase lisible, sans nom technique" do
    sign_in("b.keller")
    patch "/app/admin/policies/#{versions.last.public_id}", params: { policy: { body_doc: { fr: doc({ "type" => "paragraph" }), de: doc(para("Helm")) }.to_json } }
    expect(response).to have_http_status(:unprocessable_content)
    details = response.parsed_body["details"].join(" ")
    expect(details).to include("Le texte en FR (langue de référence) est vide")
    expect(details).not_to match(/Body doc|i18n|n'est pas valide/)
  end

  it "c7 : un double envoi de « Remettre en vigueur » ne crée qu'une version (le second reçoit 409)" do
    sign_in("b.keller")
    2.times { post "/app/admin/policies/#{versions.first.public_id}/restore", params: { working: versions.last.public_id } }
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body["details"].first).to include("modifié par quelqu'un d'autre")
    expect(with_tenant(acme) { Policy.where(kind: "internal").pluck(:version, :active).sort }).to eq([ [ 1, false ], [ 2, false ], [ 3, true ] ])
    post "/app/admin/policies/#{versions.first.public_id}/restore"
    expect(response).to have_http_status(:bad_request) # sans la version de travail vue : refusé
  end

  it "c3 : deux éditeurs d'une version jamais signée ne s'écrasent plus (409 au second, changement du premier gardé)" do
    sign_in("b.keller")
    get "/app/admin/policies/#{versions.last.public_id}"
    seen = response.parsed_body.dig("policy", "revision") # les deux écrans ouverts sur la même révision
    patch "/app/admin/policies/#{versions.last.public_id}", params: { revision: seen, policy: { validity_days: 30 } }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("policy", "version")).to eq(2) # jamais signée : modifiée sur place
    patch "/app/admin/policies/#{versions.last.public_id}", params: { revision: seen, policy: { title_i18n: { fr: "Titre du second" } } }
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body["details"].first).to include("modifié par quelqu'un d'autre")
    expect(with_tenant(acme) { versions.last.reload.slice(:validity_days, :version) }).to eq("validity_days" => 30, "version" => 2)
    expect(with_tenant(acme) { versions.last.reload.title_i18n["fr"] }).not_to eq("Titre du second")
  end

  it "c3 : sur la même version, la révision vue la veille est refusée, la révision courante est acceptée" do
    sign_in("b.keller")
    get "/app/admin/policies/#{versions.last.public_id}"
    seen = response.parsed_body.dig("policy", "revision")
    with_tenant(acme) { versions.last.update!(validity_days: 200) } # autre éditeur, entre-temps
    patch "/app/admin/policies/#{versions.last.public_id}", params: { revision: seen, policy: { validity_days: 30 } }
    expect(response).to have_http_status(:conflict)
    expect(with_tenant(acme) { versions.last.reload.validity_days }).to eq(200)
    get "/app/admin/policies/#{versions.last.public_id}"
    patch "/app/admin/policies/#{versions.last.public_id}", params: { revision: response.parsed_body.dig("policy", "revision"), policy: { validity_days: 30 } }
    expect(response).to have_http_status(:ok)
  end
end
