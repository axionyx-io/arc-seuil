# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13 (Axionyx 02/12 : « pouvoir dire est-ce que c'est un badge avec l'api [Exos] ou bien simplement un
# numéro de badge … c'est l'accueil qui vient juste de [mettre le] numéro … il faut pouvoir dire est-ce qu'on active
# [Exos] ou pas » ; décision A9 : « Exhaust » = Exos), CDC de la V2 point 13 E1 à E4, P5, D (Q10) ; REC-02, REC-05, REC-06,
# URG-01, URG-05, KIO-07, ADM-10 (journal).
# Réglage d'entité « Badges » à trois valeurs :
# - number : l'accueil saisit le numéro (≤ 40), modifiable, journalisé (badge.number_set), alerte de doublon entre présents,
#   numéro visible dans « Sur site », le registre, l'export des présents, la liste d'urgence (écran et PDF lu), rappel « à
#   récupérer » au départ (poste et borne) ; AUCUN appel Exos : BadgeSyncJob jamais mis en file, émission refusée ;
# - exos : comportement d'avant (badge demandé à l'arrivée, job), numéro refusé ;
# - none : ni badge Exos ni numéro.
RSpec.describe "Badges : aucun, numéro saisi par l'accueil ou Exos (V2-13)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    site_tenant = site.site_tenant_for(acme)
    # Contrôle d'accès actif sur le site, profil du bâtiment : en mode Exos, un badge partirait à chaque arrivée.
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, default_access_profile: "batiment").to_h)
  end

  after { SolidQueue::Job.where(class_name: "BadgeSyncJob", finished_at: nil).delete_all }

  def present(first, last)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: first, last_name: last, company: "Radium SA")
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago)
    end
  end

  def set_number(check_in, number) = patch("/app/check_ins/#{check_in.public_id}/badge_number", params: { badge_number: number }, as: :json)

  def badge_jobs = SolidQueue::Job.where(class_name: "BadgeSyncJob").count

  def walk_in!(first, last)
    contractor = with_tenant(acme) { VisitorType.find_by(key: "contractor") || VisitorType.install_defaults!.find { |t| t.key == "contractor" } }
    post "/app/check_ins", params: { site: site.public_id, visitor_type: contractor.public_id, host: "d.favre", paper_policy: true, tasks_confirmed: true,
                                     answers: { first_name: first, last_name: last } }, as: :json
    expect(response).to have_http_status(:created)
    with_tenant(acme) { CheckIn.find_by!(public_id: response.parsed_body.dig("check_in", "public_id")) }
  end

  def pdf_text = PDF::Reader.new(StringIO.new(response.body)).pages.map(&:text).join(" ")

  describe "en mode « numéro »" do
    before { acme.update!(badge_mode: "number") }

    it "enregistre le numéro saisi, le journalise, le montre partout et le rappelle au départ, sans jamais appeler Exos", :aggregate_failures do # rubocop:disable RSpec/ExampleLength -- un seul parcours de l'écran à chaque effet
      sign_in("a.martin")
      lise = walk_in!("Lise", "Meitner") # intervenant avec profil d'accès : en mode Exos, un badge partirait ici
      expect(with_tenant(acme) { Badge.count }).to eq(0)
      set_number(lise, " 1234 ")
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("badge_number" => "1234", "duplicates" => [])
      event = with_tenant(acme) { AuditEvent.where(action: "badge.number_set").sole }
      expect(event.after_data).to eq("badge_number" => "1234", "previous_badge_number" => nil)
      expect(event.after_data.to_s).not_to include("Meitner") # jamais de nom au journal

      get "/app/presence", params: { site: site.public_id }, as: :json
      expect(response.parsed_body["badge_mode"]).to eq("number")
      expect(response.parsed_body["rows"].sole).to include("visitor" => "Lise Meitner", "badge_number" => "1234", "badge_duplicate" => false)
      get "/app/registry", params: { site: site.public_id }, as: :json
      expect(response.parsed_body["rows"].find { |r| r["visitor"] == "Lise Meitner" }).to include("badge_number" => "1234")
      get "/app/emergency", params: { site: site.public_id }, as: :json
      expect(response.parsed_body["rows"].sole).to include("visitor" => "Lise Meitner", "badge_number" => "1234")
      get "/app/emergency.pdf", params: { site: site.public_id }
      expect(pdf_text).to include("Badge n°", "Lise Meitner", "1234")
      get "/app/presence.csv", params: { site: site.public_id }
      csv = response.body.delete_prefix("﻿")
      expect(csv.lines.first).to include("Badge n°")
      expect(csv.lines.find { |l| l.include?("Lise") }).to include("1234")

      post "/app/check_ins/#{lise.public_id}/departure", as: :json
      expect(response.parsed_body.dig("check_in", "badge_number")).to eq("1234")
      # Après le départ : le numéro reste au registre (historique), il n'est plus modifiable.
      set_number(lise, "99")
      expect(response).to have_http_status(:unprocessable_content)
      expect(badge_jobs).to eq(0)
      expect(Seuil::Adapters::AccessControl::Fake::STORE[:calls]).to be_empty
    end

    it "refuse l'émission d'un badge Exos et ne met jamais BadgeSyncJob en file, même par le filet de 5 minutes" do
      sign_in("a.martin")
      marie = present("Marie", "Curie")
      post "/app/check_ins/#{marie.public_id}/badge", as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["details"].join).to include("Exos")
      BadgeExpiryJob.perform_now
      expect(badge_jobs).to eq(0)
      expect(with_tenant(acme) { BadgeLifecycle.expected?(marie) }).to be(true) # consigne de badge au récapitulatif
    end

    it "signale un même numéro donné à deux présents du site, sans le refuser, et le marque sur les deux lignes" do
      sign_in("a.martin")
      marie = present("Marie", "Curie")
      max = present("Max", "Planck")
      set_number(marie, "A-12")
      set_number(max, "a-12")
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["duplicates"]).to eq([ "Marie Curie" ])
      get "/app/presence", params: { site: site.public_id }, as: :json
      expect(response.parsed_body["rows"].map { |r| [ r["visitor"], r["badge_duplicate"] ] }).to contain_exactly([ "Marie Curie", true ], [ "Max Planck", true ])
      set_number(max, "13")
      get "/app/presence", params: { site: site.public_id }, as: :json
      expect(response.parsed_body["rows"].map { |r| r["badge_duplicate"] }).to eq([ false, false ])
      expect(with_tenant(acme) { AuditEvent.where(action: "badge.number_set").order(:id).map { |e| e.after_data["badge_number"] } }).to eq(%w[A-12 a-12 13])
    end

    it "efface un numéro vidé, refuse un numéro trop long ou mal formé, et ne journalise pas un numéro inchangé" do
      sign_in("a.martin")
      marie = present("Marie", "Curie")
      set_number(marie, "7")
      set_number(marie, "7")
      set_number(marie, "")
      expect(response.parsed_body["badge_number"]).to be_nil
      set_number(marie, "1" * 21) # 20 caractères au plus
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["details"].join).to include("20")
      set_number(marie, "<script>")
      expect(response).to have_http_status(:unprocessable_content)
      expect(with_tenant(acme) { AuditEvent.where(action: "badge.number_set").count }).to eq(2)
    end

    it "refuse l'hôte et la sécurité (403) et le passage d'une autre entité (404)" do
      marie = present("Marie", "Curie")
      %w[d.favre c.rossi].each do |login|
        sign_in(login)
        set_number(marie, "5")
        expect(response).to have_http_status(:forbidden)
        delete "/app/session"
      end
      globex.update!(badge_mode: "number")
      other = with_tenant(globex) { create(:check_in) }
      sign_in("a.martin")
      set_number(other, "5")
      expect(response).to have_http_status(:not_found)
      expect(with_tenant(globex) { other.reload.badge_number }).to be_nil
    end

    it "rappelle à la borne le badge à rendre au départ" do
      marie = present("Marie", "Curie")
      with_tenant(acme) { marie.update!(badge_number: "88") }
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
      post "/kiosk/departures", params: { tenant: acme.public_id, token: with_tenant(acme) { QrToken.departure(marie) } }
      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include("left" => true, "badge_number" => "88") # plus la salutation d'au revoir (lot A)
    end
  end

  describe "en mode « Exos » (comportement d'avant, valeur des entités existantes)" do
    it "demande le badge à l'arrivée (job), refuse le numéro saisi et ne rappelle aucun numéro à la borne" do
      expect(acme.badge_mode).to eq("exos")
      sign_in("a.martin")
      lise = walk_in!("Lise", "Meitner")
      expect(with_tenant(acme) { Badge.where(check_in: lise).sole }).to have_attributes(sync_state: "pending", access_profile: "contractor")
      expect(badge_jobs).to eq(1)
      set_number(lise, "1234")
      expect(response).to have_http_status(:unprocessable_content)
      get "/app/presence", params: { site: site.public_id }, as: :json
      expect(response.parsed_body["badge_mode"]).to eq("exos")
      expect(response.parsed_body["rows"].sole["badge"]).to include("state" => "pending", "mode" => "simulated")
      get "/app/presence.csv", params: { site: site.public_id }
      expect(response.body.lines.first).not_to include("Badge")
    end
  end

  describe "en mode « aucun badge »" do
    before { acme.update!(badge_mode: "none") }

    it "n'émet aucun badge, refuse le numéro et l'émission manuelle, sans job" do
      sign_in("a.martin")
      lise = walk_in!("Lise", "Meitner")
      expect(with_tenant(acme) { Badge.count }).to eq(0)
      set_number(lise, "1")
      expect(response).to have_http_status(:unprocessable_content)
      post "/app/check_ins/#{lise.public_id}/badge", as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(badge_jobs).to eq(0)
      marie = present("Marie", "Curie")
      expect(with_tenant(acme) { BadgeLifecycle.expected?(marie) }).to be(false)
    end
  end

  it "règle le mode à l'écran « Entité », journalisé, et refuse une valeur inconnue" do
    sign_in("b.keller")
    get "/app/admin/tenant", as: :json
    expect(response.parsed_body.dig("tenant", "badge_mode")).to eq("exos")
    patch "/app/admin/tenant", params: { tenant: { badge_mode: "number" } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(acme.reload.badge_mode).to eq("number")
    expect(with_tenant(acme) { AuditEvent.where(action: "tenant.updated").last.after_data["fields"] }).to eq([ "badge_mode" ])
    patch "/app/admin/tenant", params: { tenant: { badge_mode: "exhaust" } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(acme.reload.badge_mode).to eq("number")
  end
end
