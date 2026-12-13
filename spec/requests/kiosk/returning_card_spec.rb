# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, KIO-07, KIO-14, ADM-05, ADM-08, RGPD-02, URG-01, V2-2, V2-4
# Point 2 de la fiche V2 (Axionyx, validé : « afficher sa fiche contact plutôt que : C'est bien vous ? ») ; plan rév. 4.
# - La fiche est calculée par le SERVEUR : champs standard visibles de l'entité ; civilité, prénom, nom, entreprise,
#   fonction en clair ; e-mail et téléphone jamais en valeur (indication masquée) ; rien d'autre ; jamais en aperçu.
# - RÈGLE UNIQUE : la borne n'écrit JAMAIS la fiche. Ce que la personne déclare part avec le passage (declared_*), imprimé
#   à la place de la fiche (badge, étiquette, évacuation, registre, avis à l'hôte, heures des intervenants).
# - B3 : prénom et nom de la fiche (normalize_name) et e-mail non retapé = jeton gardé ; un champ obligatoire vide est
#   satisfait par la fiche gardée ; une fiche retirée ne prête RIEN (contrôle, point 1).
RSpec.describe "Kiosque : fiche du contact au « déjà venu » (point 2)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "visitor" } } }
  let(:camille) do
    with_tenant(acme) do
      create(:visitor, first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil", email: "camille.exempla@exemple.ch",
                       salutation: "ms", phone: "+41 21 555 01 53", job_title: "Directrice", custom_fields: { "plaque" => "VD 1234" })
    end
  end

  def host_token = TenantDirectory.host_token("d.favre", acme)

  def came_before!(visitor = camille)
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "left")
      create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: 1.day.ago, left_at: 1.day.ago + 1.hour)
    end
  end

  def confirm(email = camille.email)
    post "/kiosk/returning", params: { tenant: acme.public_id, email: email, locale: "fr" }
    expect(response.parsed_body.dig("candidates", 0, "kind")).to eq("returning")
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: response.parsed_body.dig("candidates", 0, "ref"), locale: "fr" }
    response.parsed_body
  end

  def card_fields(body) = body.dig("card", "fields").to_h { |f| [ f["key"], f.slice("value", "hint") ] }

  def show!(*keys) = with_tenant(acme) { visitor_type.form_fields.where(key: keys).update_all(requirement: "optional") } # rubocop:disable Rails/SkipsModelValidations

  def walk_in(token, answers)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: host_token,
                                       returning: token, answers: answers, locale: "fr" }
  end

  def card_answers = { salutation: "ms", first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil" }

  before do
    map_groups!(acme)
    visitor_type # champs standard de l'entité installés avant la fiche
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "montre la fiche : champs visibles en clair, e-mail masqué, jamais la valeur ni rien de sensible", :aggregate_failures do
    came_before!
    body = confirm
    expect(card_fields(body)).to eq("salutation" => { "value" => "ms" }, "first_name" => { "value" => "Camille" },
                                    "last_name" => { "value" => "Exempla" }, "company" => { "value" => "Exempla Conseil" },
                                    "email" => { "value" => nil, "hint" => "c•••@•••.ch" })
    expect(response.body).not_to include("camille.exempla", "exemple.ch", "555", "Directrice", "VD 1234", camille.public_id)
  end

  it "fonction et téléphone activés par l'entité : fonction en clair, téléphone « •••• 53 » seulement" do
    came_before!
    show!("job_title", "phone")
    fields = card_fields(confirm)
    expect(fields["job_title"]).to eq("value" => "Directrice")
    expect(fields["phone"]).to eq("value" => nil, "hint" => "•••• 53")
    expect(response.body).not_to include("555", "21 ")
  end

  it "jamais de fiche en aperçu (ADM-08)" do
    came_before!
    allow(Current).to receive(:preview?).and_return(true)
    expect(confirm).not_to have_key("card")
  end

  it "B3 : rien de modifié, e-mail non retapé : même fiche, aucun refus, fiche intacte, déclaré = fiche" do
    came_before!
    token = confirm["token"]
    expect { walk_in(token, card_answers) }.not_to change { with_tenant(acme) { Visitor.count } }
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      check_in = CheckIn.order(:id).last
      expect(check_in.visitor).to eq(camille)
      expect([ check_in.declared_company, check_in.declared_salutation ]).to eq([ "Exempla Conseil", "ms" ])
      expect(AuditEvent.where(action: "kiosk.qr_rejected")).to be_empty
    end
  end

  it "B3 : nom en majuscules ou sans accents, e-mail retapé à l'identique (casse) : jeton gardé" do
    greek = with_tenant(acme) { create(:visitor, first_name: "Ελένη", last_name: "Παπαδοπούλου", email: "eleni@exemple.gr") }
    came_before!(greek)
    token = confirm("eleni@exemple.gr")["token"]
    walk_in(token, first_name: "ΕΛΈΝΗ", last_name: "ΠΑΠΑΔΟΠΟΎΛΟΥ", email: "Eleni@Exemple.GR")
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { CheckIn.order(:id).last.visitor }).to eq(greek)
    expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected") }).to be_empty
  end

  it "B3 : téléphone obligatoire non retapé ne bloque pas ; la visite ne le marque pas « saisi à la borne »" do
    came_before!
    with_tenant(acme) { visitor_type.form_fields.where(key: "phone").update_all(requirement: "required") } # rubocop:disable Rails/SkipsModelValidations
    walk_in(confirm["token"], card_answers)
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      check_in = CheckIn.order(:id).last
      expect(VisitVisitor.find_by(visit: check_in.visit, visitor: camille).sms_phone_source).not_to eq("kiosk")
    end
  end

  it "fiche retirée (nom changé) : elle ne prête RIEN ; un téléphone obligatoire vide est une erreur de saisie" do
    came_before!
    with_tenant(acme) { visitor_type.form_fields.where(key: "phone").update_all(requirement: "required") } # rubocop:disable Rails/SkipsModelValidations
    walk_in(confirm["token"], card_answers.merge(last_name: "Autrenom"))
    expect(response).to have_http_status(:unprocessable_content), response.body
    expect(response.parsed_body.dig("fields", "phone")).to be_present, response.body
    expect(response.body).not_to include("555")
  end

  it "la borne n'écrit JAMAIS la fiche ; la société déclarée part avec le passage et s'imprime", :aggregate_failures do
    came_before!
    show!("job_title")
    camille.update_columns(salutation: nil) # rubocop:disable Rails/SkipsModelValidations -- champ vide de la fiche, rempli à la borne
    walk_in(confirm["token"], card_answers.merge(salutation: "mr", company: "Globex SA", job_title: "Acheteuse"))
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      fiche = camille.reload
      expect([ fiche.salutation, fiche.company, fiche.job_title ]).to eq([ nil, "Exempla Conseil", "Directrice" ])
      check_in = CheckIn.order(:id).last
      expect([ check_in.declared_salutation, check_in.declared_company, check_in.declared_job_title ]).to eq([ "mr", "Globex SA", "Acheteuse" ])
      expect(check_in.shown_company).to eq("Globex SA")
      expect(LabelPdf.new(check_in).send(:content_for, check_in).texts["company"]).to eq("Globex SA")
      expect(ContractorHours.send(:company_of, check_in)).to eq("Globex SA")
      raw = ActiveRecord::Base.connection.select_value("SELECT declared_company FROM check_ins WHERE id = #{check_in.id}")
      expect(raw).not_to include("Globex")
    end
  end

  # Geste 7 de la revue de code du 13/12 (mineur m1) : la fiche reste « Madame » jusqu'à « Appliquer » à l'accueil, mais la borne
  # salue ce passage avec la civilité choisie, à l'arrivée comme au départ (QR ou e-mail), dans chaque langue de l'entité.
  it "civilité changée à la borne : salutation du PASSAGE à l'arrivée et au départ, fiche intacte", :aggregate_failures do
    came_before!
    walk_in(confirm["token"], card_answers.merge(salutation: "mr"))
    expect(response).to have_http_status(:created)
    hello = { "fr" => "Monsieur Exempla", "de" => "Herr Exempla", "en" => "Mr Exempla" }
    hello.each { |locale, name| expect(response.parsed_body.dig("greeting", locale, "hello")).to include(name) }
    check_in = with_tenant(acme) { CheckIn.order(:id).last }
    expect(with_tenant(acme) { camille.reload.salutation }).to eq("ms")

    post "/kiosk/departures/by_email", params: { tenant: acme.public_id, email: camille.email, locale: "fr" }
    ref = response.parsed_body.dig("candidates", 0, "ref")
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: ref, locale: "fr" }
    expect(response.parsed_body.dig("greeting", "fr", "hello")).to include("Monsieur Exempla")
    post "/kiosk/departures", params: { tenant: acme.public_id, token: with_tenant(acme) { QrToken.departure(check_in) } }
    expect(response).to have_http_status(:created)
    hello.each { |locale, name| expect(response.parsed_body.dig("greeting", locale, "goodbye")).to include(name) }
  end

  # Même chemin pour les autres champs corrigés : un nom changé retire la fiche (B3), le passage porte le nom tapé
  # (salutation rendue par la tablette, étiquette et badge Exos au nom tapé) ; la fonction ne sert ni à la salutation
  # ni au badge ni à l'étiquette, elle part avec le passage (declared_job_title).
  it "nom corrigé : ni salutation ni étiquette au nom de la fiche ; fonction déclarée sur le passage", :aggregate_failures do
    came_before!
    show!("job_title")
    walk_in(confirm["token"], card_answers.merge(last_name: "Exempla-Martin", job_title: "Acheteuse"))
    expect(response).to have_http_status(:created)
    expect(response.parsed_body).not_to have_key("greeting")
    with_tenant(acme) do
      check_in = CheckIn.order(:id).last
      expect([ check_in.visitor.first_name, check_in.visitor.last_name ]).to eq([ "Camille", "Exempla-Martin" ])
      expect(LabelPdf.new(check_in).send(:content_for, check_in).texts["name"]).to eq("Camille Exempla-Martin")
      expect(check_in.shown_job_title).to eq("Acheteuse")
      expect(camille.reload.last_name).to eq("Exempla")
    end
  end

  it "l'effacement RGPD oublie aussi la société déclarée (heures des intervenants)" do
    came_before!
    walk_in(confirm["token"], card_answers.merge(company: "Globex SA"))
    allow(ContractorHours).to receive(:forget_company!).and_return(0)
    with_tenant(acme) do
      CheckIn.where(visitor: camille).update_all(left_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      DataSubject.new(camille.reload).erase!
    end
    expect(ContractorHours).to have_received(:forget_company!).with("Exempla Conseil")
    expect(ContractorHours).to have_received(:forget_company!).with("Globex SA")
  end
end
