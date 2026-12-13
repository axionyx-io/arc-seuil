# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-04 (liste partagée entre les entités d'un même site, sur décision des deux
# administrateurs) : un seul accord → aucun partage ; les deux → correspondance signalée à la sécurité de l'entité
# visitée seulement, sans rien de l'entrée de l'autre entité ; retrait unilatéral → coupure ; jamais un autre site ;
# lecture inter-entités journalisée.
RSpec.describe "Liste de surveillance partagée sur un site (SEC-04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }

  before do
    map_groups!(acme)
    map_groups!(globex)
    with_tenant(globex) { create(:watchlist_entry, first_name: "Marie", last_name: "Curie", company: nil, kind: "banned", reason: "Motif Globex confidentiel") }
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def share!(tenant, value = true) = hall.site_tenant_for(tenant).update_settings!(shared_watchlist: value)

  # Chaque arrivée part d'un site sans passage ouvert : la même personne revient après être partie (un seul passage
  # ouvert par personne et par site, URG-01/REC-05).
  def arrive!(last_name = "Curie")
    leave_open_check_ins!(acme, hall)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: { first_name: "Marie", last_name: last_name } }
    expect(response).to have_http_status(:created)
  end

  def alerts = with_tenant(acme) { WatchlistAlert.order(:id).to_a }

  it "ne partage rien tant qu'une seule des deux entités l'a activé" do
    share!(acme)
    arrive!
    share!(acme, false)
    share!(globex)
    arrive!
    expect(alerts).to be_empty
  end

  it "signale à la sécurité d'Acme la correspondance avec la liste de Globex, sans rien de l'entrée, journalisé" do
    share!(acme)
    share!(globex)
    arrive!
    alert = alerts.sole
    expect(alert).to have_attributes(watchlist_entry_id: nil, entry_kind: "banned", match_kind: "strict", shared_source_tenant_id: globex.id)
    expect(with_tenant(globex) { WatchlistAlert.count }).to eq(0) # l'alerte va à l'entité visitée seulement
    sign_in("c.rossi") # sécurité d'Acme
    get "/app/watchlist_alerts", as: :json
    row = response.parsed_body["alerts"].sole
    expect(row).to include("entry" => nil, "shared_from" => "Globex SA", "kind" => "banned")
    expect(response.body).not_to include("Motif Globex confidentiel")
    reads = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "cross_tenant.read" && e.after_data["scope"] == "watchlist_share" }
    expect(reads).not_to be_empty
  end

  it "coupe le partage dès qu'une entité le retire, et ne lit jamais la liste d'une entité d'un autre site" do
    share!(acme)
    share!(globex)
    share!(globex, false)
    arrive!
    other = create(:site, tenants: [ globex ])
    other.site_tenant_for(globex).update_settings!(shared_watchlist: true)
    arrive!
    expect(alerts).to be_empty
  end

  def events(tenant, action) = CrossTenant::AuditTrail.events_for(tenant).select { |e| e.action == action }

  # Points durs d'Axionyx (14/11 10h14) : journal des deux côtés ; entité voisine du même site sans accord = rien lu,
  # rien écrit chez elle, rien d'elle dans l'alerte.
  it "journalise chez l'entité dont la liste est lue, sans nom ni résultat, et ne lit jamais une voisine sans accord", :aggregate_failures do
    voisine = create(:tenant) # troisième entité du site, sans accord
    hall.site_tenants.create!(tenant: voisine)
    with_tenant(voisine) { create(:watchlist_entry, first_name: "Marie", last_name: "Curie", company: nil, kind: "vip", reason: "Motif de la voisine") }
    share!(acme)
    share!(globex)
    arrive!
    expect(alerts.map(&:shared_source_tenant_id)).to eq([ globex.id ]) # la voisine n'a pas donné son accord
    consulted = events(globex, "watchlist_share.consulted").sole
    expect(consulted.after_data).to eq("by" => acme.public_id)
    expect([ consulted.subject_type, consulted.subject_id ]).to eq([ "Site", hall.id ])
    expect(events(acme, "cross_tenant.read").map { |e| e.after_data["tenants"] }).to include([ globex.id ])
    expect(events(voisine, "watchlist_share.consulted")).to be_empty
    expect(with_tenant(voisine) { WatchlistAlert.count }).to eq(0)
    expect(CrossTenant::AuditTrail.events_for(globex).map { |e| e.after.to_s }.join).not_to include("Curie", "Marie")
  end

  # Revue de sécurité (MEDIUM-1), décision Axionyx 14/11 10h29 : contrôle contre la liste partagée à l'ARRIVÉE
  # seulement ; une pré-annonce ne sonde jamais la liste de la voisine (ni alerte, ni lecture, ni trace chez elle).
  it "ne contrôle pas la liste partagée à la pré-annonce, puis signale le même nom à son arrivée", :aggregate_failures do
    share!(acme)
    share!(globex)
    sign_in("a.martin")
    post "/app/visits", params: { visit: { site: hall.public_id, visitor_type: visitor_type.public_id, scheduled_at: 1.day.from_now.iso8601,
                                           duration_min: 60, host: "d.favre" },
                                  visitors: [ { first_name: "Marie", last_name: "Curie" } ] }, as: :json
    expect(response).to have_http_status(:created)
    job = SolidQueue::Job.where(class_name: "WatchlistCheckJob").last
    with_tenant(acme) { WatchlistCheckJob.perform_now(*ActiveJob::Arguments.deserialize(job.arguments["arguments"])) }
    expect(alerts).to be_empty
    expect(events(globex, "watchlist_share.consulted")).to be_empty
    expect(events(acme, "cross_tenant.read").select { |e| e.after_data["scope"] == "watchlist_share" }).to be_empty
    arrive!
    expect(alerts.map { |a| [ a.trigger, a.shared_source_tenant_id ] }).to eq([ [ "arrival", globex.id ] ])
  end
end
