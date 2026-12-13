# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-01, REC-05, KIO-03, KIO-04, REC-04 (constat d'Axionyx cadré par Axionyx le 28/11 20h35,
# règle 5). Une personne déjà présente qui refait « sans rendez-vous » (même nom + e-mail, donc même fiche) ouvrait un
# second passage : deux badges, deux lignes sur la liste d'urgence. Au plus UN passage ouvert par fiche et par site :
# - borne (sans rendez-vous et pré-annoncé) : message neutre, sans heure ni détail ; aucun second passage, badge, ni
#   effet extérieur (e-mail, Wi-Fi, étiquette) ;
# - poste d'accueil : avertissement et passage en cours (identifiant public) ;
# - garanti par la base : l'index unique refuse un second passage ouvert même sans passer par le contrôle applicatif.
RSpec.describe "Un seul passage ouvert par personne et par site (URG-01, REC-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) do
    with_tenant(acme) do
      VisitorType.install_defaults!.first
    end
  end
  let(:answers) { { first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example" } }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def walk_in(**overrides)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: answers }.merge(overrides)
  end

  def open_check_ins = with_tenant(acme) { CheckIn.present.count }

  def queued_jobs = SolidQueue::Job.count

  it "refuse un second « sans rendez-vous » de la même personne à la borne, avec un message neutre et sans aucun effet" do
    walk_in
    expect(response).to have_http_status(:created)
    jobs = queued_jobs
    notifications = with_tenant(acme) { Notification.count }
    badges = with_tenant(acme) { Badge.count }
    walk_in
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "already_present", "fields" => { "_base" => "already_present" })
    expect(response.body).not_to match(/\d{1,2}:\d{2}|Curie|Favre|check_in/) # ni heure, ni nom, ni identifiant
    expect(open_check_ins).to eq(1)
    expect(with_tenant(acme) { [ Visit.count, VisitVisitor.count, Notification.count, Badge.count ] }).to eq([ 1, 1, notifications, badges ])
    expect(queued_jobs).to eq(jobs) # ni e-mail, ni badge, ni Wi-Fi, ni étiquette mis en file
  end

  it "refuse aussi l'arrivée pré-annoncée (QR) d'une personne déjà présente, avec le même message" do
    walk_in
    token = with_tenant(acme) do
      visitor = Visitor.sole
      visit = create(:visit, site: hall, visitor_type: visitor_type, host_user: User.find_by!(login: "d.favre"), scheduled_at: Time.current)
      QrToken.arrival(create(:visit_visitor, visit: visit, visitor: visitor), origin: "invitation")
    end
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body["error"]).to eq("already_present")
    expect(open_check_ins).to eq(1)
  end

  it "accepte une nouvelle arrivée après le départ" do
    walk_in
    with_tenant(acme) { ArrivalRecorder.depart!(CheckIn.sole, origin: "desk") }
    walk_in
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { [ CheckIn.count, CheckIn.present.count ] }).to eq([ 2, 1 ])
  end

  it "avertit le poste d'accueil et donne le passage en cours" do
    walk_in
    current = with_tenant(acme) { CheckIn.sole }
    sign_in("a.martin")
    post "/app/check_ins", params: { site: hall.public_id, visitor_type: visitor_type.public_id, host: "d.favre", answers: answers }, as: :json
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include("error" => "already_present", "check_in" => current.public_id)
    expect(response.parsed_body["details"].join).to include("déjà ouvert")
    expect(open_check_ins).to eq(1)
  end

  it "est garanti par la base : un second passage ouvert de la même fiche est refusé par l'index unique" do
    walk_in
    existing = with_tenant(acme) { CheckIn.sole }
    expect do
      with_tenant(acme) { CheckIn.create!(visit: existing.visit, visitor: existing.visitor, site: hall, arrived_at: Time.current, origin: "desk") }
    end.to raise_error(ActiveRecord::RecordNotUnique)
  end

  # G5 finale d'Axionyx du 28/11 22h49 : chaque refus à la borne est journalisé, sans nom ni e-mail.
  it "journalise chaque refus à la borne (sans rendez-vous et pré-annoncé), sans nom ni e-mail" do
    walk_in
    walk_in
    token = with_tenant(acme) do
      visit = create(:visit, site: hall, visitor_type: visitor_type, host_user: User.find_by!(login: "d.favre"), scheduled_at: Time.current)
      QrToken.arrival(create(:visit_visitor, visit: visit, visitor: Visitor.sole), origin: "invitation")
    end
    post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
    refusals = with_tenant(acme) { AuditEvent.where(action: "kiosk.walkin_refused").order(:id).to_a }
    expect(refusals.map(&:after_data)).to eq([ { "site" => hall.public_id, "reason" => "already_present", "kind" => "walk_in" },
                                               { "site" => hall.public_id, "reason" => "already_present", "kind" => "expected" } ])
    expect(refusals.map { |e| [ e.subject_type, e.subject_id, e.actor_label ] }.uniq).to eq([ [ "Site", hall.id, "kiosk:#{kiosk.public_id}" ] ])
    expect(refusals.map { |e| "#{e.before}#{e.after}#{e.actor_label}" }.join).not_to match(/curie|marie|radium/i)
  end

  # Retouche d'Axionyx du 28/11 23h18 : le site nommé dans la ligne, à l'écran (Journal) et dans l'export CSV, comme les
  # autres lignes de borne ; libellé allemand « Kiosk ».
  # Heure FIXÉE : export « hier → aujourd'hui » en date UTC, faux entre 00 h et 01 h à Zurich.
  it "nomme le site de la ligne de refus au Journal et dans l'export CSV, en allemand avec « Kiosk »", :midday do
    walk_in
    walk_in
    sign_in("b.keller")
    get "/app/audit_events", params: { action_name: "kiosk.walkin_refused" }, as: :json
    expect(response.parsed_body["site_names"]).to include(hall.public_id => "Hall commun")
    get "/app/audit_events.csv", params: { from: 1.day.ago.to_date.iso8601, to: Date.current.iso8601, locale: "de" }
    row = response.body.lines.find { |line| line.include?("Ankunft am Kiosk abgelehnt") || line.include?("kiosk.walkin_refused") }
    expect(row).to include("Hall commun")
    expect(row).not_to include(hall.public_id)
  end

  # Contrôle d'Axionyx du 29/11 01h24 (règle 5) : la personne déjà présente est refusée dès l'écran d'identité, par un
  # appel neutre (même réponse, même ligne d'audit que le refus final ; 204 sinon, fiche connue ou non) ; et un refus
  # final ne garde AUCUNE signature (la signature n'est écrite que dans la transaction de l'arrivée).
  def presence_check(identity) = post("/kiosk/presence_check", params: { tenant: acme.public_id, identity: identity }, as: :json)

  it "refuse dès l'identité une personne déjà présente, avec la réponse du refus final ; 204 neutre sinon" do
    walk_in
    presence_check(answers.slice(:first_name, :last_name, :email))
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "already_present", "fields" => { "_base" => "already_present" })
    expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.walkin_refused").last.after_data }).to include("reason" => "already_present", "kind" => "walk_in")
    with_tenant(acme) { create(:visitor, first_name: "Pierre", last_name: "Curie", email: "pierre@radium.example") } # fiche sans passage ouvert
    [ { first_name: "Pierre", last_name: "Curie", email: "pierre@radium.example" }, { first_name: "Ada", last_name: "Inconnue", email: "ada@x.example" } ].each do |identity|
      presence_check(identity)
      expect([ response.status, response.body ]).to eq([ 204, "" ]) # même réponse : rien ne dit si une fiche existe
    end
    expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.walkin_refused").count }).to eq(1)
  end

  it "ne garde aucune signature quand l'arrivée finale est refusée (signature et passage dans la même transaction)" do
    policy = with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, validity_days: 365) }
    with_tenant(acme) do # Lise est présente (arrivée au poste, sans signature)
      ArrivalRecorder.walk_in!(site: hall, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner", email: "lise@x.example"),
                               host_user: User.find_or_create_by!(login: "d.favre") { |u| u.name = "David Favre" }, visitor_type: visitor_type, origin: "desk")
    end
    signed = { signature: "data:image/png;base64,#{Base64.strict_encode64(signature_png)}", policies: [ { id: policy.public_id, version: policy.version } ] }
    walk_in(answers: { first_name: "Lise", last_name: "Meitner", company: "", email: "lise@x.example" }, **signed)
    expect(response).to have_http_status(:conflict)
    expect(with_tenant(acme) { Signature.count }).to eq(0) # refus final : aucune signature gardée
    walk_in(**signed) # contre-épreuve : une arrivée réussie garde bien sa signature
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { Signature.count }).to eq(1)
  end
end
