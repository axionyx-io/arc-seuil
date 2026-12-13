# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10, SECU-01 (ordre d'Axionyx du 28/11, lot C). Le carnet ne trouvait une
# fiche que sur un nom ENTIER (champs chiffrés). Recherche par début de mot, 3 lettres au moins, sans déchiffrer le
# carnet : jetons des 3 premières lettres de chaque mot du nom, du prénom et de l'entreprise, chiffrés de façon
# déterministe comme name_normalized (ADR-0005 : égalité stricte en SQL), puis affinage en mémoire sur les seules fiches
# candidates. Jamais une fiche d'une autre entité ni hors du carnet de l'acteur ; aucun préfixe en clair en base.
RSpec.describe "Carnet : recherche par début de nom", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  def book(tenant, first, last, company = nil, owner: nil)
    with_tenant(tenant) { create(:visitor, first_name: first, last_name: last, company: company, owner_user: owner) }
  end

  def names(query)
    get "/app/visitors", params: { q: query }, as: :json
    expect(response).to have_http_status(:ok)
    response.parsed_body["visitors"].map { |v| "#{v['first_name']} #{v['last_name']}" }
  end

  before do
    map_groups!(acme)
    book(acme, "Marie", "Fontaine", "Radium SA")
    book(acme, "Jean", "de la Fontaine")
    book(acme, "Paul", "Dupont", "Fonderie Acme")
    book(acme, "Émile", "Zola")
    book(globex, "Marc", "Fontana", "Globex SA")
  end

  it "trouve par les 3 premières lettres d'un mot du nom, du prénom ou de l'entreprise, sans accent ni majuscule" do
    sign_in("a.martin")
    expect(names("Fon")).to contain_exactly("Marie Fontaine", "Jean de la Fontaine", "Paul Dupont")
    expect(names("fonta")).to contain_exactly("Marie Fontaine", "Jean de la Fontaine")
    expect(names("fonta mar")).to eq([ "Marie Fontaine" ])
    expect(names("emi")).to eq([ "Émile Zola" ])
    expect(names("Rad")).to eq([ "Marie Fontaine" ])
    expect(response.parsed_body["total"]).to eq(1)
    expect(names("Fontaine")).to contain_exactly("Marie Fontaine", "Jean de la Fontaine") # le nom entier marche toujours
  end

  it "ne cherche pas par préfixe en dessous de 3 lettres, et ne trouve jamais une fiche d'une autre entité" do
    sign_in("a.martin")
    expect(names("Fo")).to be_empty
    expect(names("Fontana")).to be_empty # Globex
    expect(response.body).not_to include("Globex", "Marc")
  end

  it "reste dans le carnet personnel de l'hôte" do
    favre = User.find_or_create_by!(login: "d.favre") { |u| u.name = "David Favre" }
    book(acme, "Anne", "Fontenay", owner: favre)
    sign_in("d.favre")
    expect(names("fon")).to eq([ "Anne Fontenay" ])
  end

  it "ne garde aucun préfixe en clair en base, et retire les jetons d'une fiche anonymisée ou supprimée" do
    raw = VisitorSearchToken.connection.select_all("SELECT token FROM visitor_search_tokens").rows.flatten
    expect(raw.size).to be >= 10
    expect(raw.join(" ").downcase).not_to match(/\b(fon|mar|rad|dup|zol|emi)\b/)
    visitor = with_tenant(acme) { Visitor.find_by!(name_normalized: "fontaine marie") }
    with_tenant(acme) do
      visitor.update!(first_name: nil, last_name: RetentionPurge::ANONYMOUS, company: nil, email: nil, anonymized_at: Time.current) # comme la purge
      expect(VisitorSearchToken.where(visitor_id: visitor.id).count).to eq(0)
      other = Visitor.find_by!(name_normalized: "zola emile")
      expect(VisitorSearchToken.where(visitor_id: other.id).count).to eq(2)
      other.delete
      expect(VisitorSearchToken.where(visitor_id: other.id).count).to eq(0)
    end
  end
end
