# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : visiteur sans rendez-vous (KIO-04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) do
    with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      type.form_fields.create!(key: "vehicle", kind: "text", requirement: "required", label_i18n: { "fr" => "Plaque" })
      type
    end
  end
  let(:answers) { { first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example", vehicle: "VD 123" } }

  before do
    map_groups!(acme)
    map_groups!(globex)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def host_id(login, tenant = acme) = TenantDirectory.host_token(login, tenant)

  def arrive(**overrides)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: host_id("d.favre"), answers: answers }.merge(overrides)
  end

  it "trouve l'hôte (3 lettres), crée visite, visiteur, participation et passage, et répond sans donnée saisie" do
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    # Identifiant opaque, jamais le login (relecture b07).
    expect([ response.parsed_body["hosts"].sole.except("id"), response.body.include?("d.favre") ]).to eq([ { "name" => "David Favre", "department" => "Ventes" }, false ])
    arrive
    expect(response).to have_http_status(:created)
    expect(response.parsed_body).to include("host" => { "name" => "David Favre", "notified" => true })
    expect(response.body).not_to include("Curie", "radium", "VD 123")
    with_tenant(acme) do
      check_in = CheckIn.find_by!(public_id: response.parsed_body.dig("check_in", "public_id"))
      expect(check_in).to have_attributes(origin: "kiosk", kiosk: kiosk, site: hall, answers: { "vehicle" => "VD 123" })
      expect(check_in.visit).to have_attributes(status: "arrived", host_user: User.find_by!(login: "d.favre"))
      expect(check_in.visitor).to have_attributes(full_name: "Marie Curie", owner_user_id: nil)
      expect(VisitVisitor.sole.status).to eq("arrived")
    end
  end

  it "journalise la recherche et l'arrivée, et ignore toute clé hors du formulaire du type" do
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    arrive(answers: answers.merge(admin: "1", vehicle: [ "x" ]))
    expect(response.parsed_body["fields"]).to eq("vehicle" => "Champ à remplir.") # tableau ignoré : champ vide
    arrive(answers: "texte")
    expect(response).to have_http_status(:unprocessable_content)
    arrive
    with_tenant(acme) do
      expect(AuditEvent.pluck(:action)).to include("kiosk.search", "check_in.arrived")
      expect(CheckIn.sole.answers).to eq("vehicle" => "VD 123")
    end
  end

  it "rapproche un visiteur déjà connu du carnet partagé (même nom et même e-mail)" do
    arrive
    with_tenant(acme) { ArrivalRecorder.depart!(CheckIn.sole, origin: "desk") } # un passage ouvert par fiche (28/11 20h35)
    arrive
    with_tenant(acme) { expect([ Visitor.count, CheckIn.count ]).to eq([ 1, 2 ]) }
    arrive(answers: answers.merge(email: "autre@radium.example"))
    with_tenant(acme) { expect(Visitor.count).to eq(2) }
  end

  it "refuse un champ obligatoire vide, un hôte hors liste du site ou d'une autre entité, avec des messages traduits" do
    arrive(answers: answers.except(:vehicle))
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to eq("vehicle" => "Champ à remplir.")
    arrive(host: host_id("g.meier")) # collaborateur de Globex
    expect(response.parsed_body["fields"]).to eq("host" => "Valeur non valable.")
    hall.site_tenant_for(acme).update_settings!(hosts_mode: "list", host_logins: [ "a.martin" ])
    arrive
    expect(response.parsed_body["fields"]).to include("host")
    arrive(host: host_id("a.martin"), locale: "de", answers: answers.except(:last_name))
    expect(response.parsed_body["fields"]).to eq("last_name" => "Bitte ausfüllen.")
    with_tenant(acme) { expect(CheckIn.count).to eq(0) }
  end

  it "ne propose comme hôtes que ceux de l'entité choisie et disponibles sur le site" do
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "mei" }
    expect(response.parsed_body["hosts"]).to eq([])
    post "/kiosk/hosts", params: { tenant: globex.public_id, q: "mei" }
    expect(response.parsed_body["hosts"].map { |h| h["name"] }).to eq([ "Gian Meier" ])
    hall.site_tenant_for(acme).update_settings!(hosts_mode: "list", host_logins: [ "a.martin" ])
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    expect(response.parsed_body["hosts"]).to eq([])
  end

  describe "correctifs de la relecture b07" do
    it "refuse un nom de plus de 120 caractères (422, pas 500) et un jeton d'hôte d'une autre entité" do
      arrive(answers: answers.merge(last_name: "x" * 121))
      expect(response.parsed_body["fields"]).to eq("last_name" => "120 caractères au plus.")
      arrive(host: host_id("d.favre", globex))
      expect(response.parsed_body["fields"]).to eq("host" => "Champ à remplir.")
    end

    it "complète un profil existant sans écraser ce qui y figure déjà" do
      known = with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: nil, phone: "+41 21 000 00 99") }
      arrive(answers: answers.except(:email).merge(company: "radium sa"))
      with_tenant(acme) do
        expect(Visitor.count).to eq(1)
        expect(known.reload).to have_attributes(company: "Radium SA", phone: "+41 21 000 00 99")
      end
    end

    it "limite les arrivées à 10 par minute et par appareil", :frozen_clock do
      10.times { arrive(answers: {}) }
      expect(response).to have_http_status(:unprocessable_content)
      arrive
      expect(response).to have_http_status(:too_many_requests)
    end
  end

  it "prévient l'hôte par e-mail (NOT-01) et rend le QR de sortie au récapitulatif (KIO-06, KIO-07)" do
    arrive
    expect(response.parsed_body["departure_qr"]).to start_with("data:image/svg+xml;base64,")
    expect(response.parsed_body["host"]).to eq("name" => "David Favre", "notified" => true)
    with_tenant(acme) do
      notification = Notification.sole
      expect(notification).to have_attributes(template: "host_mailer.visitor_arrived", status: "queued", recipient: "d.favre@acme.example")
    end
    expect(SolidQueue::Job.last.class_name).to eq("NotificationDeliveryJob")
  end
end
