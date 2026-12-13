# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-05, VIS-08, VIS-11, VIS-13, NOT-07, SECU-09 (ordre d'Axionyx du 28/11,
# lot C). Le lien /visit/:token du visiteur n'existait que dans l'e-mail : introuvable depuis le back-office. La fiche
# de visite le donne (copier ou ouvrir) à qui peut modifier la visite : son hôte, la réception. « Nouveau lien » : jeton neuf à
# chaque fois, le précédent de même finalité révoqué, journalisé (visit_link.issued, canal « back_office », jamais le
# jeton), réponse jamais mise en cache ; une autre entité, un autre hôte ou la sécurité n'obtiennent rien.
RSpec.describe "Lien du visiteur depuis la fiche de visite", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:favre) { User.find_or_create_by!(login: "d.favre") { |u| u.name = "David Favre" } }
  let(:visit) do
    with_tenant(acme) do
      create(:visit, site: site, visitor_type: visitor_type, host_user: favre, scheduled_at: 2.days.from_now).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      end
    end
  end
  let(:participation) { with_tenant(acme) { visit.visit_visitors.first } }

  def link!(purpose: "cancel", id: visit.public_id, participation_id: participation.public_id)
    post "/app/visits/#{id}/visitor_link", params: { participation: participation_id, purpose: purpose }, as: :json
  end

  def issued = with_tenant(acme) { AuditEvent.where(action: "visit_link.issued").order(:id).to_a }

  def guest_path(url) = URI(url).request_uri

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  it "montre sur la fiche les liens que l'hôte peut créer, par participation (identifiant public)" do
    sign_in("d.favre")
    get "/app/visits/#{visit.public_id}", as: :json
    links = response.parsed_body.dig("visit", "visitor_links")
    purposes = with_tenant(acme) { VisitorLinks.purposes(visit, participation.visitor) }
    expect(links).to eq([ { "participation" => participation.public_id, "name" => "Marie Curie", "purposes" => purposes } ])
    expect(links.first["purposes"]).to include("cancel")
  end

  it "crée pour l'hôte un lien qui ouvre la page du visiteur, jamais mis en cache, journalisé sans le jeton" do
    sign_in("d.favre")
    link!
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    body = response.parsed_body
    expect(body).to include("purpose" => "cancel", "uses" => 1)
    expect(body["url"]).to match(%r{\Ahttp://www\.example\.com/visit/[^/?]+\?locale=fr\z})
    expect(issued.map { |e| [ e.actor_label, e.subject_type, e.after_data ] }).to eq([ [ "d.favre", "VisitLink", { "purpose" => "cancel", "channel" => "back_office" } ] ])
    token = URI(body["url"]).path.split("/").last
    expect(AuditEvent.connection.select_all("SELECT * FROM audit_events").rows.flatten.join).not_to include(token)
    get guest_path(body["url"])
    expect(response).to have_http_status(:ok)
  end

  it "donne un nouveau jeton à chaque « Nouveau lien » et révoque le précédent de même finalité" do
    sign_in("d.favre")
    link!
    first = response.parsed_body["url"]
    post "/app/visits/#{visit.public_id}/visitor_link", params: { participation: participation.public_id, purpose: "cancel", renew: true }, as: :json
    second = response.parsed_body["url"]
    expect(second).not_to eq(first)
    get guest_path(first)
    expect(response).to have_http_status(:gone) # un seul lien vivant par finalité
    get guest_path(second)
    expect(response).to have_http_status(:ok)
  end

  it "est ouvert à la réception, fermé à la sécurité (lecture seule) et introuvable pour un autre hôte" do
    sign_in("a.martin")
    link!
    expect(response).to have_http_status(:ok)
    expect(issued.last.actor_label).to eq("a.martin")
    sign_in("c.rossi")
    link!
    expect(response).to have_http_status(:forbidden)
    other = with_tenant(acme) do # visite d'un autre hôte : d.favre ne la voit pas
      create(:visit, site: site, visitor_type: visitor_type, host_user: create(:user), scheduled_at: 2.days.from_now).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, last_name: "Autre"))
      end
    end
    sign_in("d.favre")
    link!(id: other.public_id, participation_id: with_tenant(acme) { other.visit_visitors.first.public_id })
    expect(response).to have_http_status(:not_found)
    expect(issued.size).to eq(1)
  end

  it "est introuvable depuis une autre entité" do
    sign_in("f.dubois", slug: "globex") # administrateur de Globex
    link!
    expect(response).to have_http_status(:not_found)
    expect(issued).to be_empty
  end

  it "refuse une finalité qui ne s'applique pas, une participation annulée ou inconnue et une visite qui n'est plus attendue" do
    sign_in("d.favre")
    link!(purpose: "sign") # aucun règlement à signer pour ce type
    expect(response).to have_http_status(:unprocessable_content)
    link!(purpose: "inconnue")
    expect(response).to have_http_status(:unprocessable_content)
    link!(participation_id: "00000000-0000-0000-0000-000000000000")
    expect(response).to have_http_status(:not_found)
    with_tenant(acme) { participation.update!(status: "cancelled") }
    link!
    expect(response).to have_http_status(:not_found)
    with_tenant(acme) { participation.update!(status: "expected"); visit.update!(status: "cancelled") }
    link!
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("plus attendue")
    expect(issued).to be_empty
  end
end
