# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-03, KIO-07, KIO-09 (contredites par la V2), V2-3 et V2-4 (Axionyx 02/12, vocal 42 : « toute la
# notion de rechercher par nom et prénom doit être remplacée par adresse e-mail … il n'y a pas d'autocomplétion … bonjour
# Madame Exempla ou Monsieur Specimen … quand on quitte le bâtiment, quand on arrive »). Décisions A7, Q5, Q6 d'Axionyx.
# - Les recherches par nom /kiosk/expected et /kiosk/present n'existent plus : 404.
# - Arrivée attendue par e-mail EXACT (casse et espaces ignorés) : participation attendue du jour sur ce site pour l'entité
#   choisie, la plus proche s'il y en a plusieurs ; la réponse ne donne que la référence scellée et « Camille E. » ; la
#   CONFIRMATION (décision d'Axionyx de 22h00) donne le jeton d'arrivée et la salutation rendue par le serveur, jamais
#   l'adresse ni un identifiant.
# - Départ par e-mail : passage ouvert du jour, jeton de sortie et « Au revoir Monsieur Specimen ».
# - Salutation : « Bonjour Madame Exempla » avec civilité, « Bonjour Camille Exempla » sans (jamais devinée), FR/DE/EN ;
#   aussi au QR (arrivals/lookup, puis confirmation).
# - Inconnu : réponse neutre ; débit limité par tablette (10 par minute) ; journal sans l'adresse.
RSpec.describe "Kiosque : identification par e-mail, salutation (V2-3, V2-4)", :midday do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }

  def invite(tenant, first, last, email:, salutation: nil, at: Time.current + 1.hour, site: hall)
    with_tenant(tenant) do
      visitor = create(:visitor, first_name: first, last_name: last, email: email, salutation: salutation)
      visit = create(:visit, site: site, scheduled_at: at, status: "expected")
      create(:visit_visitor, visit: visit, visitor: visitor)
    end
  end

  def by_email(path, email, locale: "fr", tenant: acme)
    post "/kiosk/#{path}", params: { tenant: tenant.public_id, email: email, locale: locale }
  end

  before { post "/kiosk/activate", params: { code: kiosk.issue_activation_code! } }

  it "n'a plus de recherche par nom : /kiosk/expected et /kiosk/present répondent 404" do
    invite(acme, "Camille", "Exempla", email: "camille.exempla@exemple.ch")
    post "/kiosk/expected", params: { tenant: acme.public_id, q: "dub" }
    expect(response).to have_http_status(:not_found)
    post "/kiosk/present", params: { tenant: acme.public_id, q: "dub" }
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include("Ex…", "Exempla")
  end

  it "trouve le rendez-vous du jour par e-mail exact (casse, espaces), salue, puis l'arrivée se fait par le même jeton" do
    invite(acme, "Camille", "Exempla", email: "camille.exempla@exemple.ch", salutation: "ms")
    body = identify_and_confirm("arrivals/by_email", "  Camille.EXEMPLA@exemple.ch ", tenant: acme)
    expect(body.dig("greeting", "fr")).to eq("hello" => "Bonjour Madame Exempla", "goodbye" => "Au revoir Madame Exempla")
    expect(body.dig("greeting", "de", "hello")).to eq("Guten Tag Frau Exempla")
    expect(body.dig("greeting", "en", "hello")).to eq("Hello Ms Exempla")
    expect(response.body).not_to include("@", "camille")
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: body["token"] }
    expect(response).to have_http_status(:created)
    expect(response.parsed_body.dig("greeting", "fr", "goodbye")).to eq("Au revoir Madame Exempla")
    expect(with_tenant(acme) { CheckIn.sole.visitor.last_name }).to eq("Exempla")
  end

  it "sans civilité, salue par le nom complet, jamais une civilité devinée du prénom" do
    invite(acme, "Camille", "Exempla", email: "camille.exempla@exemple.ch")
    expect(identify_and_confirm("arrivals/by_email", "camille.exempla@exemple.ch", tenant: acme, locale: "de")["greeting"]).to eq(
      "fr" => { "hello" => "Bonjour Camille Exempla", "goodbye" => "Au revoir Camille Exempla" },
      "de" => { "hello" => "Guten Tag Camille Exempla", "goodbye" => "Auf Wiedersehen Camille Exempla" },
      "en" => { "hello" => "Hello Camille Exempla", "goodbye" => "Goodbye Camille Exempla" }
    )
  end

  it "prend le rendez-vous le plus proche quand il y en a plusieurs le même jour" do
    far = invite(acme, "Jean", "Specimen", email: "jean.specimen@exemple.ch", at: Time.current + 4.hours)
    near = with_tenant(acme) { create(:visit_visitor, visit: create(:visit, site: hall, scheduled_at: Time.current + 30.minutes), visitor: far.visitor) }
    payload = QrToken.verify!(identify_and_confirm("arrivals/by_email", "jean.specimen@exemple.ch", tenant: acme)["token"], :arrival)
    expect(payload.public_id).to eq(near.public_id)
    expect(payload.public_id).not_to eq(far.public_id)
  end

  it "refuse de la même façon neutre un inconnu, un rendez-vous d'une autre entité, d'un autre site ou d'un autre jour" do
    invite(globex, "Gina", "Globex", email: "gina@globex.example")
    invite(acme, "Ann", "Ailleurs", email: "ann@exemple.ch", site: create(:site, name: "Annexe", tenants: [ acme ]))
    invite(acme, "Tom", "Demain", email: "tom@exemple.ch", at: 1.day.from_now)
    bodies = %w[personne@exemple.ch gina@globex.example ann@exemple.ch tom@exemple.ch].map do |email|
      by_email("arrivals/by_email", email)
      [ response.status, response.body ]
    end
    expect(bodies.uniq).to eq([ [ 404, { error: "not_found" }.to_json ] ])
    events = with_tenant(acme) { AuditEvent.where(action: "kiosk.search").map(&:after_data) }
    expect(events.map { |e| e["kind"] }.uniq).to eq([ "email_arrival" ])
    expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.search").pluck(:after).join }).not_to include("@", "exemple")
  end

  it "départ par e-mail : jeton de sortie et « Au revoir Monsieur Specimen », puis départ enregistré" do
    vv = invite(acme, "Jean", "Specimen", email: "jean.specimen@exemple.ch", salutation: "mr")
    check_in = with_tenant(acme) { ArrivalRecorder.announced!(vv, site: hall, origin: "desk") }
    body = identify_and_confirm("departures/by_email", "Jean.Specimen@exemple.ch", tenant: acme)
    expect(body.dig("greeting", "fr", "goodbye")).to eq("Au revoir Monsieur Specimen")
    expect(response.body).not_to include("@")
    expect(with_tenant(acme) { check_in.reload.left_at }).to be_nil # la lecture n'écrit rien
    post "/kiosk/departures", params: { tenant: acme.public_id, token: body["token"] }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { check_in.reload.left_at }).to be_present
    by_email("departures/by_email", "jean.specimen@exemple.ch")
    expect(response).to have_http_status(:not_found) # déjà parti
  end

  it "salue aussi à la lecture du QR de l'invitation (arrivals/lookup, puis confirmation)" do
    vv = invite(acme, "Jean", "Specimen", email: "jean.specimen@exemple.ch", salutation: "mr")
    post "/kiosk/arrivals/lookup", params: { tenant: acme.public_id, token: with_tenant(acme) { QrToken.arrival(vv, origin: "invitation") } }
    expect(response.parsed_body["candidates"].map { |c| c["label"] }).to eq([ "Jean S." ]) # plus de nom masqué « Je… Ve… »
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: response.parsed_body.dig("candidates", 0, "ref") }
    expect(response.parsed_body.dig("greeting", "fr", "hello")).to eq("Bonjour Monsieur Specimen")
  end

  it "limite les recherches par e-mail à 10 par minute et par tablette" do
    10.times { by_email("arrivals/by_email", "x#{SecureRandom.hex(2)}@exemple.ch") }
    by_email("departures/by_email", "y@exemple.ch")
    expect(response).to have_http_status(:too_many_requests)
  end
end
