# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07, URG-07, VIS-14, SECU-04, V2-9, décision d'Axionyx du 02/12 22h16 (contrôle du
# code du lot B : SMS-B2, SMS-M4, m-d, m-e).
# - Le numéro tapé à la borne reste sur la VISITE ; il ne modifie JAMAIS la fiche contact (trouvée par nom + e-mail ou nom +
#   entreprise : un tiers détournerait sinon rappels et SMS d'évacuation). L'accord durable ne vaut que pour le numéro de
#   la fiche : tapé différent, seul le SMS de CETTE visite part au numéro tapé.
# - Le retrait vaut tout de suite, visite en cours comprise : plus d'exercice ni de rappel ; une VRAIE évacuation part
#   quand même au numéro de la visite (sécurité des personnes).
# - Paramètre de case vide ou inconnu : rien ne change (seuls « true » et « false » comptent) ; la fiche contact propose le
#   retrait dès qu'un accord existe, durable ou de visite.
RSpec.describe "Numéro et accord SMS : jamais sur la fiche, retrait immédiat (décision 22h16)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) do
    with_tenant(acme) do
      Policy.update_all(active: false) # rubocop:disable Rails/SkipsModelValidations
      VisitorType.install_defaults!.find { |t| t.key == "visitor" }.tap do |type|
        type.update!(send_wifi: true)
        type.form_fields.find_by!(key: "phone").update!(requirement: "optional")
      end
    end
  end
  let(:marie) do
    with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "+41790000000") }
  end
  let(:security) { with_tenant(acme) { create(:user).tap { |u| create(:role_assignment, user: u, role: Role.built_in.find_by!(key: "security")) } } }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def walk_in(phone: "079 123 45 67", **sms)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: phone } }.merge(sms)
    expect(response).to have_http_status(:created)
    with_tenant(acme) { VisitVisitor.order(:id).last }
  end

  def evacuation_sms(drill:)
    Seuil::Adapters::Sms::Fake.reset!
    context = AuthContext.new(security, acme)
    evacuation, = CrossTenant::Emergency.start!(hall, context, drill: drill)
    CrossTenant::Emergency.send_sms!(evacuation, context, drill_confirmed: drill)
    CrossTenant::Emergency.deliver_sms!(evacuation.id)
    CrossTenant::Emergency.end!(evacuation, context)
    Seuil::Adapters::Sms::Fake.deliveries.map { |sms| sms[:to] }
  end

  it "nom + e-mail d'un contact, numéro différent : la fiche garde son numéro, la visite porte le numéro tapé, pas d'accord durable" do
    marie
    participation = walk_in(sms_consent: "true", sms_reminders: "true")
    expect(participation.visitor_id).to eq(marie.id) # même contact (nom + e-mail)
    with_tenant(acme) do
      expect(marie.reload.phone).to eq("+41790000000") # jamais écrasé par la borne
      expect(participation.reload.sms_phone).to eq("+41791234567")
      expect(marie.sms_consent_at).to be_nil # l'accord durable ne vaut que pour le numéro de la fiche
    end
  end

  # Décision 22h51 : la case des rappels n'existe que pour un contact reconnu (pré-annoncé) qui a un numéro de fiche ;
  # sans rendez-vous, aucun accord durable ne naît, même avec le bon numéro.
  it "sans rendez-vous : jamais d'accord durable ; pré-annoncé avec numéro de fiche : accord enregistré" do
    marie
    walk_in(phone: "079 000 00 00", sms_reminders: "true")
    expect(with_tenant(acme) { marie.reload.sms_consent_at }).to be_nil
    with_tenant(acme) { CheckIn.update_all(left_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
    participation = with_tenant(acme) do
      visit = create(:visit, site: hall, visitor_type: visitor_type, scheduled_at: 30.minutes.from_now)
      create(:visit_visitor, visit: visit, visitor: marie)
    end
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") }, sms_reminders: "true" }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { marie.reload.sms_consent_at }).to be_present
  end

  it "retrait pendant une visite en cours : plus d'exercice ; une vraie évacuation part au numéro de la visite" do
    marie
    participation = walk_in(sms_consent: "true")
    with_tenant(acme) { participation.update!(sms_opt_in: true) } # accord de la visite (lien), visiteur présent
    expect(evacuation_sms(drill: true)).to eq([ "+41791234567" ])
    sign_in("a.martin")
    delete "/app/visitors/#{marie.public_id}/sms_consent", as: :json
    expect(response.parsed_body["visitor"]).to include("sms_consent_active" => false)
    expect(with_tenant(acme) { participation.reload.then { |p| [ p.sms_opt_in, p.sms_wifi_consent ] } }).to eq([ false, false ])
    expect(evacuation_sms(drill: true)).to eq([]) # exercice : plus de SMS
    expect(evacuation_sms(drill: false)).to eq([ "+41791234567" ]) # vraie évacuation : numéro de la visite
  end

  it "case vide ou inconnue : rien ne change ; la fiche contact propose le retrait d'un accord de visite seul (m-d, m-e)" do
    with_tenant(acme) { marie.update!(sms_consent_at: 1.day.ago) }
    [ "", "peut-être" ].each { |value| walk_in(phone: "079 000 00 00", sms_reminders: value) && with_tenant(acme) { CheckIn.update_all(left_at: Time.current) } } # rubocop:disable Rails/SkipsModelValidations
    expect(with_tenant(acme) { marie.reload.sms_consent_at }).to be_present
    with_tenant(acme) do
      marie.update!(sms_consent_at: nil)
      visit = create(:visit, site: hall, visitor_type: visitor_type, scheduled_at: 3.days.from_now)
      create(:visit_visitor, visit: visit, visitor: marie, sms_opt_in: true)
    end
    sign_in("a.martin")
    get "/app/visitors/#{marie.public_id}", as: :json
    expect(response.parsed_body["visitor"]).to include("sms_consent_active" => true)
  end
end
