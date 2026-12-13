# frozen_string_literal: true

require "rails_helper"

# Relecture b14 : matrice des droits sur les routes de visites, rôle par rôle (CDC §4.1), modifier et annuler
# compris (VIS-08). Chaque exemple travaille sur une visite neuve : une annulation ne gêne pas le rôle suivant.
RSpec.describe "Back-office : droits sur les visites par rôle (VIS-01, VIS-02, VIS-09)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  # Visite d'un AUTRE hôte que chacun des rôles testés.
  let(:other_visit) { with_tenant(acme) { create(:visit, site: site, host_user: create(:user, login: "autre.hote")) } }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  def call(route)
    case route
    when :list then get "/app/visits"
    when :form then get "/app/visits/new"
    when :hosts then get "/app/hosts", params: { q: "fav" }
    when :show_other then get "/app/visits/#{other_visit.public_id}"
    when :resend_other then post "/app/visits/#{other_visit.public_id}/invitation"
    when :update_other then patch "/app/visits/#{other_visit.public_id}", params: { visit: { purpose: "Revue" } }
    when :cancel_other # visite neuve : celle du rôle précédent est déjà annulée
      fresh = with_tenant(acme) { create(:visit, site: site, host_user: other_visit.host_user) }
      delete "/app/visits/#{fresh.public_id}"
    when :create_for_self, :create_for_other
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-02 10:00",
                                             host: route == :create_for_other ? "autre.hote.inexistant" : nil },
                                    visitors: [ { last_name: "Curie" } ] }
    end
    response.status
  end

  # route => statut attendu pour [admin b.keller, réception a.martin, sécurité c.rossi, hôte d.favre]
  {
    list: [ 200, 200, 200, 200 ],
    form: [ 200, 200, 403, 200 ],
    hosts: [ 200, 200, 403, 403 ],
    show_other: [ 200, 200, 200, 404 ],
    resend_other: [ 200, 200, 403, 404 ], # la sécurité voit le registre sans pouvoir le modifier
    update_other: [ 200, 200, 403, 404 ],
    cancel_other: [ 200, 200, 403, 404 ],
    create_for_self: [ 201, 201, 403, 201 ],
    create_for_other: [ 422, 422, 403, 422 ]
  }.each do |route, expected|
    it "#{route} : admin=#{expected[0]} réception=#{expected[1]} sécurité=#{expected[2]} hôte=#{expected[3]}" do
      actual = %w[b.keller a.martin c.rossi d.favre].map do |login|
        sign_in(login)
        status = call(route)
        delete "/app/session"
        status
      end
      expect(actual).to eq(expected)
    end
  end

  it "ne donne rien sur Acme à un utilisateur sans rôle dans Acme (rôles seulement chez Globex)" do
    sign_in("g.meier", slug: "globex")
    [ :list, :show_other, :resend_other ].each do |route|
      status = call(route)
      expect(status == 404 || (route == :list && response.parsed_body["visits"] == [])).to be(true), "#{route} → #{status}"
    end
  end

  it "plafonne les visiteurs (500, comme l'import) et les participants (1 000) avec des messages par champ" do
    sign_in("a.martin")
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-02 10:00",
                                           participants_count: 1001 }, visitors: Array.new(501) { |i| { last_name: "V#{i}" } } }
    expect(response.parsed_body["fields"]).to eq("visitors" => "500 au plus", "participants_count" => "valeur non valable")
    get "/app/visits", params: { page: 10_000_000 }
    expect(response.parsed_body["page"]).to eq(500)
  end
end
