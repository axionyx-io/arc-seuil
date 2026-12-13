# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-02 (présence des employés, pour compléter la liste d'urgence), V2-1 ;
# décisions Q1 et E1 d'Axionyx et M4 : le pointage n'existe plus qu'au back-office (« Ma présence »), derrière un
# paramètre d'ENTITÉ coupé par défaut ; plus aucun QR personnel (aucun kiosque ne le lit) : ni image, ni renouvellement.
# Les employés présents figurent sur la liste d'urgence, dans l'appel nominal (marquage « en sécurité ») et dans le
# rapport d'évacuation, avec le même périmètre d'entités que les visiteurs ; la purge courte (fin de journée + N jours)
# efface les présences et leurs marques d'appel, même celles d'une évacuation lancée par une autre entité du site.
RSpec.describe "Présence des employés (OPT-02)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) do
    create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ],
                  assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } } ])
  end

  before do
    map_groups!(acme)
    map_groups!(globex)
    acme.update!(employee_presence_enabled: true)
    hall.site_tenant_for(acme).update_settings!("employee_presence" => true)
  end

  it "pointe ma présence sur un site activé seulement ; aucun QR personnel (ni image, ni renouvellement : M4)" do
    sign_in("d.favre")
    get "/app/employee_presence"
    expect(response.parsed_body).to eq("sites" => [ { "public_id" => hall.public_id, "name" => "Hall commun", "present" => false } ])
    post "/app/employee_presence/arrive", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body.dig("site", "present")).to be(true)
    post "/app/employee_presence/leave", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body.dig("site", "present")).to be(false)
    other = create(:site, name: "Annexe", tenants: [ acme ])
    post "/app/employee_presence/arrive", params: { site: other.public_id }, as: :json
    expect(response).to have_http_status(:not_found) # présence non activée sur ce site

    with_tenant(acme) { create(:employee_qr_code, user: User.find_by!(login: "d.favre")) } # QR d'avant la V2 : gardé en base
    get "/app/employee_presence/qr"
    expect(response).to have_http_status(:not_found)
    post "/app/employee_presence/qr", as: :json
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { EmployeeQrCode.count }).to eq(1)
  end

  it "paramètre d'entité coupé (défaut d'une entité neuve) : « Ma présence » ne propose aucun site et refuse le pointage" do
    fresh = create(:tenant, name: "Initech SA", slug: "initech")
    expect(fresh.employee_presence_enabled).to be(false)
    acme.update!(employee_presence_enabled: false)
    sign_in("d.favre")
    get "/app/employee_presence"
    expect(response.parsed_body).to eq("sites" => [])
    post "/app/employee_presence/arrive", params: { site: hall.public_id }, as: :json
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { EmployeePresence.count }).to eq(0)
  end

  it "met l'employé présent sur la liste d'urgence et dans l'appel, le marque en sécurité, et le compte au rapport" do
    sign_in("d.favre")
    post "/app/employee_presence/arrive", params: { site: hall.public_id }, as: :json
    presence = with_tenant(acme) { EmployeePresence.sole }
    sign_in("c.rossi")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"]).to contain_exactly(include("visitor" => "David Favre", "employee" => true, "host" => nil))
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    post "/app/evacuations/#{id}/roll_call/marks", params: { check_in: presence.public_id, point: "parking" }, as: :json
    expect(response.parsed_body).to include("marked" => true, "already" => false)
    get "/app/evacuations/#{id}/roll_call", as: :json
    expect(response.parsed_body["counts"]).to eq("total" => 1, "safe" => 1, "missing" => 0)
    patch "/app/evacuations/#{id}/end", as: :json
    expect(with_tenant(acme) { Evacuation.sole.report }).to include("people" => 1, "safe" => 1, "missing" => 0)
  end

  it "garde sur la liste et dans l'appel l'employé de nuit arrivé à 22 h la veille, pour une évacuation à 2 h" do
    two_am = Time.current.in_time_zone("Europe/Zurich").tomorrow.change(hour: 2)
    night = with_tenant(acme) do
      create(:employee_presence, site: hall, user: create(:user, name: "Noé Nuit"), arrived_at: two_am - 4.hours)
    end
    travel_to(two_am) # sans bloc : l'horloge :midday en pose déjà un
    sign_in("c.rossi")
    post "/app/evacuations", params: { site: hall.public_id, drill: false }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    get "/app/evacuations/#{id}/roll_call", as: :json
    expect(response.parsed_body["rows"].map { |r| r["visitor"] }).to eq([ "Noé Nuit" ])
    post "/app/evacuations/#{id}/roll_call/marks", params: { check_in: night.public_id, point: "parking" }, as: :json
    expect(response.parsed_body).to include("marked" => true)
  end

  it "ne purge jamais une présence ouverte de moins de 48 h (nuit à minuit comprise), purge l'ouverte de plus de 48 h" do
    midnight = Time.current.in_time_zone("Europe/Zurich").tomorrow.beginning_of_day + 5.minutes
    night = with_tenant(acme) { create(:employee_presence, site: hall, arrived_at: midnight - 2.hours) }
    long_open = with_tenant(acme) { create(:employee_presence, site: hall, arrived_at: midnight - 30.hours) }
    forgotten = with_tenant(acme) { create(:employee_presence, site: hall, arrived_at: midnight - 50.hours) }
    travel_to(midnight) # sans bloc : l'horloge :midday en pose déjà un
    with_tenant(acme) { RetentionPurge.new.run! }
    with_tenant(acme) { expect(EmployeePresence.pluck(:id)).to contain_exactly(night.id, long_open.id) }
    expect(EmployeePresence.unscoped.exists?(forgotten.id)).to be(false)
  end

  it "suit le périmètre des entités : Globex ne voit l'employé d'Acme que pendant une évacuation du site" do
    with_tenant(acme) { create(:employee_presence, site: hall, user: create(:user, name: "Zoé Acme")) }
    sign_in("h.rochat", slug: "globex")
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.body).not_to include("Zoé Acme")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].map { |r| r["visitor"] }).to eq([ "Zoé Acme" ])
  end

  it "purge les présences finies depuis plus d'un jour avec leurs marques d'appel, même d'une évacuation de Globex" do
    old = with_tenant(acme) { create(:employee_presence, site: hall, arrived_at: 2.days.ago, left_at: 2.days.ago + 8.hours) }
    yesterday = with_tenant(acme) { create(:employee_presence, site: hall, arrived_at: 1.day.ago, left_at: 1.day.ago + 8.hours) }
    evacuation = with_tenant(globex) { create(:evacuation, site: hall, started_at: 2.days.ago + 1.hour, ended_at: 2.days.ago + 2.hours) }
    with_tenant(globex) { RollCallMark.create!(evacuation: evacuation, employee_presence_id: old.id, marked_safe_at: 2.days.ago + 1.hour) }
    expect(with_tenant(acme) { RetentionPurge.new.preview["employee_presences"] }).to eq(1)
    with_tenant(acme) { RetentionPurge.new.run! }
    with_tenant(acme) { expect(EmployeePresence.pluck(:id)).to eq([ yesterday.id ]) }
    with_tenant(globex) { expect(RollCallMark.count).to eq(0) }
    expect(with_tenant(acme) { AuditEvent.where(action: "purge.executed").last.after_data }).to include("employee_presences" => 1)
  end

  # G5 Axionyx du 14/11 14h12 (revue review_opt02_audit, rouge de la tête (e')) : une présence ouverte par employé.
  # Écart de construction rejoué à l'horloge figée : le service construit le premier est servi le second.
  describe "une seule présence ouverte (écart de construction, index unique)" do
    let(:employee) { User.find_by!(login: "d.favre") }
    let(:start) { Time.current.change(usec: 0) }

    def open_count = with_tenant(acme) { EmployeePresence.open.where(user: employee, site: hall).count }

    before { sign_in("d.favre") } # compte de l'annuaire, membre d'Acme

    it "relit l'heure après le verrou : le service construit avant voit la présence ouverte par l'autre, sans doublon" do
      logs = []
      allow(Rails.logger).to receive(:warn).and_wrap_original { |original, message| logs << message.to_s; original.call(message) }
      with_tenant(acme) do
        travel_to(start)
        first = EmployeeCheckIn.new(site: hall, tenant: acme) # construit le premier
        travel_to(start + 1.second)
        EmployeeCheckIn.new(site: hall, tenant: acme).arrive!(employee) # servi d'abord
        travel_to(start + 2.seconds)
        first.arrive!(employee)
      end
      expect(open_count).to eq(1)
      expect(logs.join).not_to include("employee_presence.duplicate_avoided") # la présence est vue, pas rattrapée
    end

    it "rend la présence existante quand l'index unique refuse un doublon (horloge imposée), jamais une erreur" do
      with_tenant(acme) do
        EmployeeCheckIn.new(site: hall, tenant: acme, now: start + 1.second).arrive!(employee)
        result = EmployeeCheckIn.new(site: hall, tenant: acme, now: start).arrive!(employee) # ne voit pas l'arrivée d'1 s après
        expect([ result.state, result.presence&.arrived_at ]).to eq([ "arrived", start + 1.second ])
      end
      expect(open_count).to eq(1)
    end

    it "ferme la présence au départ juste après une arrivée concurrente" do
      with_tenant(acme) do
        travel_to(start)
        leaver = EmployeeCheckIn.new(site: hall, tenant: acme)
        travel_to(start + 1.second)
        EmployeeCheckIn.new(site: hall, tenant: acme).arrive!(employee)
        travel_to(start + 2.seconds)
        expect(leaver.leave!(employee).state).to eq("left")
      end
      expect(open_count).to eq(0)
    end
  end
end
