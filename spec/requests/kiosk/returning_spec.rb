# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, KIO-05, NOT-01, URG-01, V2-2 (Axionyx 02/12, vocal 42 : « je suis déjà venu, j'entre mon adresse
# e-mail … se retrouve avec déjà les informations … on continue la suite … comme si j'avais mis mon QR code »).
# Décisions A6, Q2, Q3 (+ E2), Q4, M5 d'Axionyx.
# - Rendez-vous du jour trouvé par l'e-mail : même suite que le QR (jeton d'arrivée), après « C'est bien moi ».
# - Sans rendez-vous : jeton scellé « returning » (jamais un identifiant en clair) ; l'arrivée sans rendez-vous reprend
#   la fiche (nom, entreprise, civilité, langue), rien n'est retapé, aucune nouvelle fiche ; l'hôte est prévenu.
# - Signature : aucune si la signature est valable ; redemandée si le règlement a changé (Q3) ou a expiré (E2).
# - Inconnu : message neutre (M5 : pas forcément identique à un connu) ; débit limité par tablette ; journal sans adresse.
RSpec.describe "Kiosque : « Je suis déjà venu·e » (V2-2)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "visitor" } } }
  let(:policy) { with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true) } }
  let(:camille) do
    with_tenant(acme) do
      create(:visitor, first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil", email: "camille.exempla@exemple.ch",
                       salutation: "ms", locale: "de")
    end
  end

  # « Je suis déjà venu·e » puis « C'est bien moi » (décision de 22h00 : candidats d'abord, confirmation ensuite) ; la
  # réponse laissée est celle de la confirmation, ou le refus de la recherche.
  def returning(email = "camille.exempla@exemple.ch", tenant: acme)
    post "/kiosk/returning", params: { tenant: tenant.public_id, email: email, locale: "fr" }
    return unless response.successful?

    post "/kiosk/identification/confirm", params: { tenant: tenant.public_id, ref: response.parsed_body.dig("candidates", 0, "ref"), locale: "fr" }
  end

  def host_token = TenantDirectory.host_token("d.favre", acme)

  # Règlement signé à la borne (la fiche du jeton retiré ne dispense plus) : l'arrivée est enregistrée.
  def signed = { signature: "data:image/png;base64,#{Base64.strict_encode64(signature_png)}", policies: [ { id: policy.public_id, version: policy.version } ] }

  def walk_in(token, **extra)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: host_token,
                                       returning: token, answers: {}, locale: "fr" }.merge(extra)
  end

  # Venue précédente : passage clos d'hier et signature valable du règlement actuel.
  def came_before!(signed: true)
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: camille, status: "left")
      create(:check_in, visit: visit, visitor: camille, site: hall, arrived_at: 1.day.ago, left_at: 1.day.ago + 1.hour)
      create(:signature, visitor: camille, policy: policy) if signed
    end
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "rendez-vous du jour : même suite que le QR (jeton d'arrivée), avec la salutation" do
    vv = with_tenant(acme) { create(:visit_visitor, visit: create(:visit, site: hall, scheduled_at: 1.hour.from_now), visitor: camille) }
    returning(" Camille.Exempla@EXEMPLE.ch")
    body = response.parsed_body
    expect(body).to include("kind" => "appointment")
    expect(body.dig("greeting", "fr", "hello")).to eq("Bonjour Madame Exempla")
    expect(QrToken.verify!(body["token"], :arrival).public_id).to eq(vv.public_id)
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: body["token"] }
    expect(response).to have_http_status(:created)
  end

  it "sans rendez-vous : reprend la fiche, prévient l'hôte, ne crée aucune fiche et ne redemande pas la signature valable", :aggregate_failures do
    came_before!
    returning
    body = response.parsed_body
    expect(body).to include("kind" => "returning", "locale" => "de")
    expect(body.dig("greeting", "fr", "hello")).to eq("Bonjour Madame Exempla")
    expect(response.body).not_to include("@", camille.public_id, "Exempla Conseil")
    expect { QrToken.verify!(body["token"], :returning) }.not_to raise_error
    post "/kiosk/policies", params: { tenant: acme.public_id, returning: body["token"], locale: "fr" }
    expect(response.parsed_body["policies"]).to eq([])
    expect { walk_in(body["token"]) }.not_to change { with_tenant(acme) { Visitor.count } }
    expect(response).to have_http_status(:created)
    expect(response.parsed_body).to include("host" => { "name" => "David Favre", "notified" => true })
    expect(response.parsed_body.dig("greeting", "fr", "goodbye")).to eq("Au revoir Madame Exempla")
    with_tenant(acme) do
      check_in = CheckIn.order(:id).last
      expect(check_in.visitor).to eq(camille)
      expect([ check_in.visit.host_user.login, check_in.origin ]).to eq(%w[d.favre kiosk])
      expect(Notification.where(template: "host_mailer.visitor_arrived").count).to eq(1)
      expect(Signature.where(visitor: camille).count).to eq(1) # aucune nouvelle signature
    end
  end

  # Règle tranchée par Axionyx le 07/12 15h54 (revue p14-a, décision du 02/12 23h18), correction du lot A portée par E6 :
  # un nom ou un e-mail tapés qui reconnaissent une autre personne RETIRENT le jeton (refus journalisé). Sinon quiconque
  # reprend le lien d'un autre entrerait sous son identité, et la liste d'évacuation serait fausse.
  def rejections = with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").order(:id).map { |e| e.after_data["reason"] } }

  it "identité tapée d'une autre personne : le jeton est retiré, le passage n'est jamais celui de la fiche, refus journalisé" do
    came_before!
    returning
    token = response.parsed_body["token"]
    post "/kiosk/policies", params: { tenant: acme.public_id, returning: token, visitor_type: visitor_type.public_id,
                                      identity: { first_name: "Autre", last_name: "Personne", email: "autre@exemple.ch" }, locale: "fr" }
    expect(response.parsed_body["policies"].pluck("id")).to eq([ policy.public_id ]) # la signature de la fiche ne dispense pas
    walk_in(token, answers: { first_name: "Autre", last_name: "Personne", email: "autre@exemple.ch" }, **signed)
    expect(response).to have_http_status(:created)
    expect(response.parsed_body.dig("greeting", "fr", "goodbye")).to be_nil
    with_tenant(acme) do
      expect(CheckIn.where(visitor: camille, left_at: nil)).to be_empty
      expect(camille.reload.full_name).to eq("Camille Exempla")
    end
    expect(rejections).to eq([ "identity_mismatch" ])
    expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").map(&:after).join }).not_to include("autre@exemple.ch", "Personne")
  end

  # Point 2 de la fiche V2, revue m2 : après un refus « autre personne », la tablette garde le jeton et dit new_person ;
  # même si la personne retape ensuite les noms de la fiche, celle-ci ne dispense plus du règlement (sinon impasse : la
  # tablette ne le montre pas et l'arrivée exige la signature).
  it "jeton gardé avec new_person et noms de la fiche retapés : le règlement est demandé, l'arrivée signée passe" do
    came_before!
    returning
    token = response.parsed_body["token"]
    same_names = { first_name: "Camille", last_name: "Exempla" }
    post "/kiosk/policies", params: { tenant: acme.public_id, returning: token, visitor_type: visitor_type.public_id, identity: same_names, locale: "fr" }
    expect(response.parsed_body["policies"]).to eq([]) # garde : sans new_person, la fiche dispense
    post "/kiosk/policies", params: { tenant: acme.public_id, returning: token, visitor_type: visitor_type.public_id, identity: same_names,
                                      new_person: true, locale: "fr" }
    expect(response.parsed_body["policies"].pluck("id")).to eq([ policy.public_id ])
    walk_in(token, answers: same_names, new_person: true, **signed)
    expect(response).to have_http_status(:created)
  end

  # e6-r1 : un PRÉNOM tapé différent de celui de la fiche se traite comme le nom.
  it "prénom seul tapé, différent de la fiche : le jeton est retiré, rien n'est pris ni écrit sur la fiche, refus journalisé", :aggregate_failures do
    came_before!
    returning
    token = response.parsed_body["token"]
    post "/kiosk/policies", params: { tenant: acme.public_id, returning: token, visitor_type: visitor_type.public_id,
                                      identity: { first_name: "Dominique" }, locale: "fr" }
    expect(response.parsed_body["policies"].pluck("id")).to eq([ policy.public_id ]) # la signature de la fiche ne dispense pas
    walk_in(token, answers: { first_name: "Dominique" })
    expect(response).to have_http_status(:unprocessable_content) # le nom n'est pas pris sur la fiche : il manque
    expect(response.parsed_body["fields"]).to have_key("last_name")
    with_tenant(acme) do
      expect(CheckIn.where(visitor: camille, left_at: nil)).to be_empty
      expect(camille.reload.full_name).to eq("Camille Exempla")
    end
    expect(rejections).to eq([]) # E-2 : rien pour une tentative refusée
    walk_in(token, answers: { first_name: "Dominique", last_name: "Martin" }, **signed)
    expect(response).to have_http_status(:created)
    expect(rejections).to eq([ "identity_mismatch" ]) # une seule fois, avec l'arrivée enregistrée
    expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").map(&:after).join }).not_to include("Dominique", "Martin")
  end

  it "prénom différent avec le nom et l'e-mail de la fiche : le passage porte le prénom tapé, jamais la fiche" do
    came_before!
    returning
    walk_in(response.parsed_body["token"], answers: { first_name: "Dominique", last_name: "Exempla", email: "camille.exempla@exemple.ch" }, **signed)
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      expect(CheckIn.where(visitor: camille, left_at: nil)).to be_empty
      expect(camille.reload.first_name).to eq("Camille")
      expect(CheckIn.order(:id).last.visitor.first_name).to eq("Dominique")
    end
    expect(rejections).to eq([ "identity_mismatch" ])
  end

  it "même identité tapée (nom et e-mail de la fiche) : le jeton est gardé, aucun refus" do
    came_before!
    returning
    walk_in(response.parsed_body["token"], answers: { first_name: "Camille", last_name: "Exempla", email: "camille.exempla@exemple.ch" })
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { CheckIn.order(:id).last.visitor }).to eq(camille)
    expect(rejections).to eq([])
  end

  it "redemande la signature quand le règlement a changé depuis (Q3), puis quand elle a expiré (E2)" do
    came_before!
    with_tenant(acme) { create(:policy, kind: "internal", version: 2, active: true, body_i18n: { "fr" => "Texte modifié" }) }
    returning
    token = response.parsed_body["token"]
    post "/kiosk/policies", params: { tenant: acme.public_id, returning: token, locale: "fr" }
    expect(response.parsed_body["policies"].map { |p| p["version"] }).to eq([ 2 ])
    walk_in(token)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to have_key("signature")

    with_tenant(acme) { Policy.where(version: 2).update_all(active: false) } # rubocop:disable Rails/SkipsModelValidations
    travel 366.days
    returning
    post "/kiosk/policies", params: { tenant: acme.public_id, returning: response.parsed_body["token"], locale: "fr" }
    expect(response.parsed_body["policies"].map { |p| p["version"] }).to eq([ 1 ])
  end

  it "adresse inconnue, ou d'une autre entité : message neutre, rien n'est écrit, journal sans adresse" do
    with_tenant(globex) { create(:visitor, last_name: "Globex", email: "gina@globex.example") }
    %w[personne@exemple.ch gina@globex.example].each do |email|
      returning(email)
      expect([ response.status, response.body ]).to eq([ 404, { error: "not_found" }.to_json ])
    end
    expect(with_tenant(acme) { [ CheckIn.count, Visitor.count ] }).to eq([ 0, 0 ])
    after = with_tenant(acme) { AuditEvent.where(action: "kiosk.returning").map(&:after_data) }
    expect(after).to eq([ { "result" => "not_found" }, { "result" => "not_found" } ])
  end

  it "refuse un jeton « returning » d'une autre entité ou modifié, sans rien enregistrer" do
    came_before!
    returning
    walk_in("#{response.parsed_body['token']}x")
    expect(response).to have_http_status(:unprocessable_content)
    globex_token = with_tenant(globex) { QrToken.returning(create(:visitor, last_name: "G", email: "g@g.example"), origin: "returning") }
    walk_in(globex_token)
    expect(response).to have_http_status(:unprocessable_content)
    expect(with_tenant(acme) { CheckIn.where("arrived_at > ?", 1.hour.ago).count }).to eq(0)
  end

  it "limite les recherches à 10 par minute et par tablette" do
    10.times { returning("x#{SecureRandom.hex(2)}@exemple.ch") }
    returning
    expect(response).to have_http_status(:too_many_requests)
  end
end
