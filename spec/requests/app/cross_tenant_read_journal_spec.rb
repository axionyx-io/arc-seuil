# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10, SECU-06, REC-01, REC-02, URG-01, STA-01 (ordre d'Axionyx du 28/11,
# lot C). Le Journal se remplissait d'une « Lecture entre entités d'un site partagé » toutes les 4 s environ (chaque
# relecture en direct d'un hall partagé écrivait un événement). Règle 4 gardée : toute lecture réelle qui inclut une
# autre entité reste tracée ; une rafale de relectures du MÊME écran, par la MÊME session, sur le MÊME site et le MÊME
# périmètre d'entités tient en une ligne, renouvelée après 15 minutes. Un autre écran, un autre site, un autre jour du
# registre, un autre périmètre ou une autre session écrivent une nouvelle ligne.
RSpec.describe "Journal des lectures inter-entités dédoublonné", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:initech) { create(:tenant, name: "Initech SA", slug: "initech") }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex, initech ]) }

  def share!(tenant, on: true)
    site_tenant = hall.site_tenant_for(tenant)
    site_tenant.update!(settings: site_tenant.site_settings.merge(shared_registry: on).to_h)
  end

  def present!(tenant, name)
    with_tenant(tenant) do
      visit = create(:visit, site: hall, host_user: create(:user), status: "arrived", scheduled_at: Time.current)
      create(:check_in, visit: visit, visitor: create(:visitor, first_name: "V", last_name: name), site: hall, arrived_at: 1.hour.ago)
    end
  end

  def reads = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "cross_tenant.read" }

  def presence! = get("/app/presence", params: { site: hall.public_id }, as: :json)

  before do
    map_groups!(acme)
    share!(acme)
    share!(globex)
    present!(acme, "AcmePresent")
    present!(globex, "GlobexPresent")
  end

  it "écrit UNE ligne pour 20 relectures en 5 minutes, et la première lecture est toujours tracée" do
    sign_in("a.martin")
    start = Time.current
    20.times do |i|
      travel_to(start + (i * 15).seconds) { presence! }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["rows"].pluck("visitor")).to include("V GlobexPresent") # la lecture a bien eu lieu
      expect(reads.size).to eq(1) # dès la PREMIÈRE lecture
    end
    expect(reads.first.after_data).to include("scope" => "presence", "tenants" => [ acme.id, globex.id ], "window_min" => 15)
    expect(reads.first.after_data["session"]).to be_present
  end

  it "écrit une nouvelle ligne après 15 minutes, pour un autre écran, un autre jour du registre ou un autre périmètre" do
    sign_in("a.martin")
    start = Time.current
    travel_to(start) { presence! }
    travel_to(start + 14.minutes) { presence! }
    expect(reads.size).to eq(1)
    travel_to(start + 16.minutes) { presence! } # fenêtre écoulée : la lecture est de nouveau tracée
    expect(reads.size).to eq(2)

    travel_to(start + 17.minutes) { get "/app/registry", params: { site: hall.public_id }, as: :json } # autre écran
    expect(reads.size).to eq(3)
    expect(reads.last.after_data["scope"]).to eq("site_registry")
    travel_to(start + 18.minutes) { get "/app/registry", params: { site: hall.public_id }, as: :json }
    expect(reads.size).to eq(3)
    # « Demain » au moment de CETTE lecture (start + 18 min), pas à l'heure réelle : lancé à 23:45, le serveur est déjà au
    # lendemain et « demain » vu de 23:45 serait son « aujourd'hui » (CI finale eaae95c4 passée par minuit, 28/11).
    tomorrow = ((start + 18.minutes).in_time_zone(hall.zone).to_date + 1).iso8601
    travel_to(start + 18.minutes) { get "/app/registry", params: { site: hall.public_id, date: tomorrow }, as: :json } # autre jour
    expect(reads.size).to eq(4)

    share!(initech) # une entité de plus dans le périmètre lu
    travel_to(start + 19.minutes) { presence! }
    expect(reads.size).to eq(5)
    expect(reads.last.after_data["tenants"]).to eq([ acme.id, globex.id, initech.id ])
  end

  it "écrit une nouvelle ligne pour une autre session du même compte" do
    sign_in("a.martin")
    presence!
    sign_in("a.martin") # nouvelle session (autre poste)
    presence!
    expect(reads.size).to eq(2)
    expect(reads.map { |e| e.after_data["session"] }.uniq.size).to eq(2)
  end

  it "ne trace rien quand seule l'entité courante est lue" do
    share!(globex, on: false)
    sign_in("a.martin")
    3.times { presence! }
    expect(reads).to be_empty
  end
end
