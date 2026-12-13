# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-03, KIO-07, KIO-14, V2-2, V2-3, V2-4 ; revue du code du lot A (A2) et décisions d'Axionyx de
# 22h00 :
# (1) BLOQUANT — depuis le TÉLÉPHONE (KIO-14), jamais de reconnaissance « déjà venu » ni de dispense de signature (garde
#     de sécurité du 27/11, MEDIUM 2) : le visiteur y suit le chemin d'un nouveau visiteur. Décision de 22h28 (format
#     commun avec le lot 14) : la recherche par e-mail (arrivée, départ, déjà venu) est FERMÉE au téléphone ; chaque jeton
#     d'identification porte son ORIGINE dans la charge scellée (invitation, email, returning ; name_search réservé), jamais
#     en clair ; depuis le téléphone, seule l'origine « invitation » vaut dispense, un ancien jeton sans origine non ;
# (2) avant « Est-ce bien vous ? », la réponse ne porte QUE le prénom et l'initiale du nom (« Marie C. ») et une
#     référence scellée : ni hôte, ni entreprise, ni nom complet, ni salutation ; tout le reste vient APRÈS la confirmation ;
# (3) une adresse partagée par plusieurs personnes donne la liste « Qui êtes-vous ? » (prénom + initiale), chacune peut
#     arriver ET partir, la liste d'urgence reste juste (une ligne par personne) ;
# (4) la réponse confirmée porte les faits du lot 14 : `facts: { returning:, policy_due: }`, deux booléens calculés par
#     le serveur (épreuve commune spec/fixtures/journeys/kiosk_returning.json, empreinte vérifiée).
RSpec.describe "Kiosque : identification en deux temps, adresse partagée, téléphone, faits (V2-2, V2-3, V2-4)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:fixture) { Rails.root.join("spec/fixtures/journeys/kiosk_returning.json") }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def invite(first, last, email, salutation: nil, company: "Radium SA")
    with_tenant(acme) do
      visitor = create(:visitor, first_name: first, last_name: last, email: email, salutation: salutation, company: company)
      create(:visit_visitor, visit: create(:visit, site: hall, scheduled_at: 1.hour.from_now), visitor: visitor)
    end
  end

  def came_before(first, last, email, salutation: nil)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: first, last_name: last, email: email, salutation: salutation)
      visit = create(:visit, site: hall, scheduled_at: 3.days.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "left")
      create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
      visitor
    end
  end

  def identify(path, email) = post("/kiosk/#{path}", params: { tenant: acme.public_id, email: email, locale: "fr" })
  def confirm(ref) = post("/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: ref, locale: "fr" })

  it "(2) avant confirmation : prénom et initiale seulement, aucune donnée de plus dans le JSON ; tout vient après" do
    vv = invite("Marie", "Curie", "marie@radium.example", salutation: "ms")
    identify("arrivals/by_email", "marie@radium.example")
    body = response.parsed_body
    expect(body.keys).to eq([ "candidates" ])
    expect(body["candidates"].map { |c| c.keys.sort }).to eq([ %w[label ref] ])
    expect(body["candidates"].sole["label"]).to eq("Marie C.")
    expect(response.body).not_to include("Curie", "Madame", "Radium", "Favre", "@", vv.public_id, "greeting", "host")
    post "/kiosk/arrivals/lookup", params: { tenant: acme.public_id, token: with_tenant(acme) { QrToken.arrival(vv, origin: "invitation") } }
    expect(response.parsed_body).to eq("candidates" => [ { "ref" => response.parsed_body.dig("candidates", 0, "ref"), "label" => "Marie C." } ])

    confirm(response.parsed_body.dig("candidates", 0, "ref"))
    confirmed = response.parsed_body
    expect(confirmed).to include("kind" => "appointment", "host" => { "name" => vv.visit.host_user.name })
    expect(confirmed.dig("greeting", "fr", "hello")).to eq("Bonjour Madame Curie")
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: confirmed["token"] }
    expect(response).to have_http_status(:created)
  end

  it "(3) adresse partagée : « Qui êtes-vous ? » (prénom + initiale), chacun arrive et part, une ligne par personne à l'urgence" do
    invite("Marie", "Curie", "famille@radium.example")
    invite("Pierre", "Curie", "famille@radium.example")
    identify("arrivals/by_email", "famille@radium.example")
    candidates = response.parsed_body["candidates"]
    expect(candidates.map { |c| c["label"] }).to contain_exactly("Marie C.", "Pierre C.")
    candidates.each do |candidate|
      confirm(candidate["ref"])
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: response.parsed_body["token"] }
      expect(response).to have_http_status(:created)
    end
    roster = ActsAsTenant.with_tenant(acme) { CrossTenant::Emergency.roster(hall, AuthContext.new(create(:user), acme), journal: false) }
    expect(roster.map(&:visitor_name)).to contain_exactly("Marie Curie", "Pierre Curie")

    identify("departures/by_email", "famille@radium.example")
    departures = response.parsed_body["candidates"]
    expect(departures.map { |c| c["label"] }).to contain_exactly("Marie C.", "Pierre C.")
    confirm(departures.find { |c| c["label"] == "Pierre C." }["ref"])
    expect(response.parsed_body.dig("greeting", "fr", "goodbye")).to eq("Au revoir Pierre Curie")
    post "/kiosk/departures", params: { tenant: acme.public_id, token: response.parsed_body["token"] }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { CheckIn.where(left_at: nil).map { |c| c.visitor.first_name } }).to eq([ "Marie" ])

    came_before("Anne", "Curie", "famille@radium.example")
    identify("returning", "famille@radium.example")
    expect(response.parsed_body["candidates"].map { |c| c["label"] }).to include("Anne C.")
  end

  it "(1) depuis le téléphone (KIO-14) : aucune reconnaissance « déjà venu », aucune dispense de signature" do
    camille = came_before("Camille", "Exempla", "camille@exemple.ch")
    with_tenant(acme) { create(:signature, visitor: camille, policy: create(:policy, kind: "internal", version: 1, active: true)) }
    url = nil # QR « Continuer sur mon téléphone » de la tablette, ouvert par le téléphone (comme spec/requests/kiosk/remote_spec.rb)
    allow(QrImage).to receive(:data_uri).and_wrap_original { |original, value| (url = value) && original.call(value) }
    post "/kiosk/remote"
    path = URI(url).request_uri
    phone = open_session
    phone.get path
    remote = { KioskApp::BaseController::REMOTE_HEADER => Rack::Utils.parse_query(URI(path).query)["token"] }
    phone.post "/kiosk/returning", params: { tenant: acme.public_id, email: "camille@exemple.ch" }, headers: remote
    expect(phone.response).to have_http_status(:not_found)
    returning_token = with_tenant(acme) { QrToken.returning(camille, origin: "returning") }
    phone.post "/kiosk/policies", params: { tenant: acme.public_id, returning: returning_token, locale: "fr" }, headers: remote
    expect(phone.response.parsed_body["policies"].map { |p| p["kind"] }).to include("internal") # tous les règlements, aucune dispense
    type = with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "visitor" } }
    phone.post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                             returning: returning_token, answers: {}, locale: "fr" }, headers: remote
    expect(phone.response).to have_http_status(:unprocessable_content)
    expect(with_tenant(acme) { CheckIn.where(left_at: nil).count }).to eq(0)
  end

  it "(1) origine scellée : un jeton d'une recherche par e-mail rejoué depuis le téléphone ne dispense pas ; l'invitation si" do # rubocop:disable RSpec/ExampleLength -- jeton rejoué de la tablette au téléphone, de bout en bout
    camille = with_tenant(acme) { create(:visitor, first_name: "Camille", last_name: "Exempla", email: "camille@exemple.ch") }
    vv = with_tenant(acme) { create(:visit_visitor, visit: create(:visit, site: hall, scheduled_at: 1.hour.from_now), visitor: camille) }
    with_tenant(acme) { create(:signature, visitor: camille, policy: create(:policy, kind: "internal", version: 1, active: true)) }
    identify("arrivals/by_email", "camille@exemple.ch")
    confirm(response.parsed_body.dig("candidates", 0, "ref"))
    by_email = response.parsed_body["token"]
    expect(response.body).not_to include("origin", "email\"")
    expect(Seuil::SealedToken.read(:qr, by_email, purpose: :arrival)).to include("o" => "email")
    post "/kiosk/policies", params: { tenant: acme.public_id, token: by_email, locale: "fr" }
    expect(response.parsed_body["policies"]).to eq([]) # à la tablette : inchangé (dispense par la signature valable)

    url = nil
    allow(QrImage).to receive(:data_uri).and_wrap_original { |original, value| (url = value) && original.call(value) }
    post "/kiosk/remote"
    path = URI(url).request_uri
    phone = open_session
    phone.get path
    remote = { KioskApp::BaseController::REMOTE_HEADER => Rack::Utils.parse_query(URI(path).query)["token"] }
    %w[arrivals/by_email departures/by_email returning].each do |route|
      phone.post "/kiosk/#{route}", params: { tenant: acme.public_id, email: "camille@exemple.ch" }, headers: remote
      expect(phone.response).to have_http_status(:not_found), route
    end
    phone.post "/kiosk/policies", params: { tenant: acme.public_id, token: by_email, locale: "fr" }, headers: remote
    expect(phone.response.parsed_body["policies"].map { |p| p["kind"] }).to eq([ "internal" ]) # aucune dispense
    # Ancien jeton, sans origine : QrToken.generate exige désormais l'origine (E6, C14-1), il est donc scellé ici à la main,
    # au format d'avant.
    old = Seuil::SealedToken.generate(:qr, { "id" => vv.public_id, "t" => acme.public_id, "exp" => 1.day.from_now.to_i,
                                             "s" => vv.visit.scheduled_at.to_i }, purpose: :arrival)
    phone.post "/kiosk/policies", params: { tenant: acme.public_id, token: old, locale: "fr" }, headers: remote
    expect(phone.response.parsed_body["policies"].map { |p| p["kind"] }).to eq([ "internal" ])
    invitation = with_tenant(acme) { QrToken.arrival(vv, origin: "invitation") } # QR de l'invitation : origine « invitation »
    phone.post "/kiosk/policies", params: { tenant: acme.public_id, token: invitation, locale: "fr" }, headers: remote
    expect(phone.response.parsed_body["policies"]).to eq([])
  end

  describe "(4) faits du lot 14 (épreuve commune kiosk_returning.json)" do
    let(:cases) { JSON.parse(fixture.read).fetch("cases").index_by { |c| c["scenario"] } }
    let(:policy) { with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true) } }

    def facts_for(path, email)
      identify(path, email)
      confirm(response.parsed_body.dig("candidates", 0, "ref"))
      response.parsed_body["facts"]
    end

    # Empreinte mise à jour à l'assemblage d'E6 sur G (07/12) : l'épreuve commune gagne la preuve « returning_token » et
    # deux cas (nom et e-mail tapés sans jeton ; jeton seul) ; les cas lus ici sont inchangés.
    it "utilise l'épreuve partagée, à l'empreinte près" do
      expect(Digest::SHA256.file(fixture).hexdigest).to eq("6356037968a584e6cdd78aca83a702d190e4a6a349a73627623e3d0424075a2c")
    end

    it "inconnu : reconnu par son rendez-vous, jamais venu, aucun règlement actif sur le site" do
      invite("Ada", "Lovelace", "ada@exemple.ch")
      expect(facts_for("arrivals/by_email", "ada@exemple.ch")).to eq(cases.fetch("inconnu").dig("context", "facts"))
    end

    it "déjà venu, signature valable" do
      visitor = came_before("Jean", "Specimen", "jean@exemple.ch")
      with_tenant(acme) { create(:signature, visitor: visitor, policy: policy) }
      expect(facts_for("returning", "jean@exemple.ch")).to eq(cases.fetch("déjà venu, signature valable").dig("context", "facts"))
    end

    it "déjà venu, signature expirée" do
      visitor = came_before("Jean", "Specimen", "jean@exemple.ch")
      with_tenant(acme) { create(:signature, visitor: visitor, policy: policy, signed_at: 400.days.ago, expires_at: 35.days.ago) }
      expect(facts_for("returning", "jean@exemple.ch")).to eq(cases.fetch("déjà venu, signature expirée").dig("context", "facts"))
    end

    it "reconnu, jamais venu, jamais signé" do
      policy
      invite("Lise", "Meitner", "lise@exemple.ch")
      expect(facts_for("arrivals/by_email", "lise@exemple.ch")).to eq(cases.fetch("reconnu, jamais venu, jamais signé").dig("context", "facts"))
    end
  end
end
