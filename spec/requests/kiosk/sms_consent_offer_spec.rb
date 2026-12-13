# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07, VIS-14, V2-7, V2-9, règles d'Axionyx du 02/12 (remarque 2 du 2e contrôle au
# geste du lot B, puis décision 21h33 : accord PAR USAGE). Une seule règle, SmsConsentOffer, pour la borne et pour
# l'arrivée pré-annoncée (lot A) :
# - case Wi-Fi (cette visite) : Wi-Fi invité actif sur le site, type qui remet l'accès Wi-Fi ET champ « Téléphone » demandé
#   (règle d'avant ; Wi-Fi du site : remarque R1 du geste A+B+C du 07/12) ;
# - case des rappels (accord durable) : seulement pour un contact RECONNU dont la fiche porte un numéro saisi au
#   back-office (décision 22h51) ; jamais sans rendez-vous (contact inconnu), jamais pour une visite de groupe.
RSpec.describe "Kiosque : quand proposer les accords SMS (SmsConsentOffer)", :roles do
  let(:acme) { create(:tenant, :acme, internal_install: true) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) do
    with_tenant(acme) do
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
      VisitorType.install_defaults!.find { |t| !t.group_visit && !t.screen?(:tasks) }.tap { |t| t.update!(send_wifi: false) }
    end
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def site_wifi!(enabled)
    link = hall.site_tenant_for(acme)
    link.update!(settings: link.site_settings.merge(wifi_enabled: enabled).to_h)
  end

  def phone_requirement!(requirement) = with_tenant(acme) { visitor_type.form_fields.find_by!(key: "phone").update!(requirement: requirement) }

  def offered
    get "/kiosk/state", headers: { "Accept" => "application/json" }
    type = response.parsed_body["tenants"].sole["visitor_types"].find { |t| t["public_id"] == visitor_type.public_id }
    type.slice("sms_wifi_offered", "sms_reminders_offered")
  end

  def arrive(last_name, phone: "079 123 45 67")
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Marie", last_name: last_name, email: "#{last_name.downcase}@radium.example", phone: phone },
                                       sms_consent: "true", sms_reminders: "true" }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { VisitVisitor.order(:id).last.then { |vv| [ vv.sms_wifi_consent, vv.visitor.sms_consent_at.present? ] } }
  end

  it "téléphone demandé, type sans Wi-Fi : aucune case sans rendez-vous, aucun accord enregistré" do
    phone_requirement!("optional")
    expect(offered).to eq("sms_wifi_offered" => false, "sms_reminders_offered" => false)
    expect(arrive("Curie")).to eq([ false, false ])
  end

  it "téléphone masqué et aucun numéro : rien n'est demandé, aucun accord enregistré" do
    phone_requirement!("hidden")
    with_tenant(acme) { visitor_type.update!(send_wifi: true) }
    expect(offered).to eq("sms_wifi_offered" => false, "sms_reminders_offered" => false)
    expect(arrive("Meitner", phone: nil)).to eq([ false, false ])
    with_tenant(acme) { expect(AuditEvent.where(action: "visit.sms_consent")).to be_empty }
  end

  it "numéro déjà connu du contact : la case des rappels lui est proposée (arrivée pré-annoncée, lot A)" do
    phone_requirement!("hidden")
    known = with_tenant(acme) { create(:visitor, first_name: "Lise", last_name: "Noether", phone: "+41791234567") }
    expect(with_tenant(acme) { SmsConsentOffer.reminders?(visitor_type: visitor_type, visitor: known) }).to be(true)
    expect(with_tenant(acme) { SmsConsentOffer.reminders?(visitor_type: visitor_type, visitor: nil) }).to be(false)
  end

  it "type qui remet le Wi-Fi : la case Wi-Fi seule sans rendez-vous, pour cette visite (hors installation interne aussi)" do
    acme.update!(internal_install: false)
    site_wifi!(true)
    phone_requirement!("optional")
    with_tenant(acme) { visitor_type.update!(send_wifi: true) }
    expect(offered).to eq("sms_wifi_offered" => true, "sms_reminders_offered" => false)
    expect(arrive("Hodgkin")).to eq([ true, false ])
  end

  # R1 : aucun SMS Wi-Fi ne part quand le site n'a pas le Wi-Fi invité (GuestWifi.enabled?) ; la case n'est donc pas
  # proposée et un accord envoyé quand même n'est ni enregistré ni journalisé.
  it "Wi-Fi invité désactivé sur le site : aucune case Wi-Fi, aucun accord enregistré ni journalisé" do
    site_wifi!(false)
    phone_requirement!("optional")
    with_tenant(acme) { visitor_type.update!(send_wifi: true) }
    expect(offered).to eq("sms_wifi_offered" => false, "sms_reminders_offered" => false)
    expect(arrive("Franklin")).to eq([ false, false ])
    with_tenant(acme) { expect(AuditEvent.where(action: "visit.sms_consent")).to be_empty }
  end
end
