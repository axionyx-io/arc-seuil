# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07, URG-07, SECU-04, V2-9, décision d'Axionyx du 02/12 22h16 (1) et (2), contrôle du
# code du lot B : SMS-B3, SMS-M6, m-f.
# - Un contact retrouvé à la borne (nom + e-mail, ou nom + entreprise) SANS numéro ne reçoit JAMAIS le numéro tapé : sinon
#   un tiers poserait son numéro, l'accord durable et recevrait rappels et SMS d'évacuation ;
# - le numéro tapé et joignable est gardé sur la VISITE, case cochée ou non : la vraie évacuation part à ce numéro ;
# - le carnet calcule l'accord actif de toute la page en une requête.
RSpec.describe "Borne : contact sans numéro, numéro tapé (SMS-B3, SMS-M6)", :roles do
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
  let!(:marie) do
    with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: nil) }
  end
  let(:security) { with_tenant(acme) { create(:user).tap { |u| create(:role_assignment, user: u, role: Role.built_in.find_by!(key: "security")) } } }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def walk_in(**sms)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: { first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "079 123 45 67" } }.merge(sms)
    expect(response).to have_http_status(:created)
    with_tenant(acme) { VisitVisitor.order(:id).last }
  end

  def real_evacuation_sms
    context = AuthContext.new(security, acme)
    evacuation, = CrossTenant::Emergency.start!(hall, context, drill: false)
    CrossTenant::Emergency.send_sms!(evacuation, context)
    CrossTenant::Emergency.deliver_sms!(evacuation.id)
    Seuil::Adapters::Sms::Fake.deliveries.map { |sms| sms[:to] }
  end

  it "contact sans numéro + case des rappels : la fiche reste sans numéro et sans accord ; la visite garde le numéro tapé" do
    participation = walk_in(sms_reminders: "true")
    expect(participation.visitor_id).to eq(marie.id)
    with_tenant(acme) do
      expect([ marie.reload.phone, marie.sms_consent_at ]).to eq([ nil, nil ])
      expect(participation.reload.sms_phone).to eq("+41791234567")
    end
  end

  it "aucune case cochée : le numéro tapé est quand même sur la visite, et la vraie évacuation part à ce numéro" do
    participation = walk_in
    expect(with_tenant(acme) { participation.reload.then { |p| [ p.sms_phone, p.sms_opt_in, p.sms_wifi_consent ] } }).to eq([ "+41791234567", false, false ])
    expect(real_evacuation_sms).to eq([ "+41791234567" ])
  end

  it "case des rappels jamais proposée sans numéro de fiche (back-office), ni sans rendez-vous ; aucun rappel par SMS" do
    visitor_type
    get "/kiosk/state", headers: { "Accept" => "application/json" }
    type = response.parsed_body["tenants"].sole["visitor_types"].find { |t| t["public_id"] == visitor_type.public_id }
    expect(type["sms_reminders_offered"]).to be(false) # sans rendez-vous : contact inconnu
    participation = with_tenant(acme) do
      visit = create(:visit, site: hall, visitor_type: visitor_type, scheduled_at: 1.hour.from_now)
      create(:visit_visitor, visit: visit, visitor: marie)
    end
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: with_tenant(acme) { QrToken.arrival(participation, origin: "invitation") } } # « Est-ce bien vous ? » (lot A)
    expect(response.parsed_body["sms"]).to eq("reminders_offered" => false, "reminders_consented" => false)
    walk_in(sms_reminders: "true")
    later = with_tenant(acme) do
      visit = create(:visit, site: hall, visitor_type: visitor_type, scheduled_at: 3.days.from_now)
      create(:visit_visitor, visit: visit, visitor: marie)
    end
    expect(with_tenant(acme) { VisitReminder.sms?(later.reload) }).to be(false)
  end

  it "carnet : l'accord actif de toute la page est lu en une seule requête (m-f)" do
    with_tenant(acme) do
      3.times { |i| create(:visitor, first_name: "P#{i}", last_name: "Curie", sms_consent_at: Time.current) }
      # Accord de visite seul pour deux contacts : il faut lire leurs participations, en une seule requête.
      2.times do |i|
        visit = create(:visit, site: hall, visitor_type: visitor_type, scheduled_at: 2.days.from_now)
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "V#{i}", last_name: "Curie"), sms_opt_in: true)
      end
    end
    sign_in("a.martin")
    queries = []
    callback = ->(*, payload) { queries << payload[:sql] if payload[:sql].include?("`visit_visitors`") }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { get "/app/visitors", as: :json }
    expect(response.parsed_body["visitors"].count { |v| v["sms_consent_active"] }).to eq(5)
    expect(queries.size).to be <= 1
  end
end
