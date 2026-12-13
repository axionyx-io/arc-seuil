# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 E2 (maintenant, dans N minutes, à une date et une heure du site), E3 (voir, modifier et
# annuler une publication programmée : défaut M3 du verdict P14), P6 (état par tablette sans donnée personnelle, créneau
# proposé), P7 (journal) ; une seule permission (settings.manage).
RSpec.describe "Publication de la tablette : back-office (V2-18)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:part) do
    Module.new do
      class << self
        attr_accessor :draft
      end
      def self.preview(_site_tenant) = { "title" => draft.to_s }
      def self.served_now(_site_tenant) = { "title" => "en service" }
      def self.freeze!(site_tenant) = preview(site_tenant)
      def self.serve(_part, _site_tenant) = {}
      def self.check(_site_tenant) = []
    end
  end

  before do
    KioskPublication.register(:demo, part)
    map_groups!(acme)
    sign_in("b.keller")
  end

  after { KioskPublication.unregister(:demo) }

  def overview = (get("/app/admin/kiosk_releases", params: { site: site.public_id }) && response.parsed_body)

  it "publie maintenant, puis programme à une date et une heure du site, modifie l'heure et annule", :frozen_clock do
    travel_to zone.local(2026, 12, 2, 18, 34)
    expect(overview).to include("published" => nil, "scheduled" => nil)
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    expect(response).to have_http_status(:created)
    expect(response.parsed_body["published"]).to include("number" => 1, "state" => "published")

    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "at", date: "2026-12-03", time: "06:30" }
    scheduled = response.parsed_body["scheduled"]
    expect(scheduled).to include("number" => 2, "publish_at" => zone.local(2026, 12, 3, 6, 30).utc.iso8601) # 6 h 30 heure du site

    patch "/app/admin/kiosk_releases/#{scheduled['id']}", params: { when: "in", minutes: 45 }
    expect(response.parsed_body["scheduled"]["publish_at"]).to eq(45.minutes.from_now.utc.iso8601)

    delete "/app/admin/kiosk_releases/#{scheduled['id']}"
    expect(response.parsed_body).to include("scheduled" => nil)
    expect(response.parsed_body["published"]).to include("number" => 1)
    actions = with_tenant(acme) { AuditEvent.where("action LIKE 'kiosk_release.%'").order(:id).pluck(:action) }
    expect(actions).to eq(%w[kiosk_release.published kiosk_release.scheduled kiosk_release.rescheduled kiosk_release.cancelled])
  end

  it "refuse une heure passée, inexistante (heure d'été) ou un délai hors 1 à 1440 minutes, sans rien créer" do
    travel_to zone.local(2026, 12, 2, 18, 34)
    [ { when: "at", date: "2026-12-02", time: "06:30" }, { when: "at", date: "2027-03-28", time: "02:30" },
      { when: "at", date: "demain", time: "6h" }, { when: "in", minutes: 0 }, { when: "in", minutes: 2000 },
      { when: "plus_tard" } ].each do |body|
      post "/app/admin/kiosk_releases", params: body.merge(site: site.public_id)
      expect(response).to have_http_status(:unprocessable_content), body.inspect
    end
    expect(with_tenant(acme) { KioskRelease.count }).to eq(0)
  end

  it "dit si le brouillon a changé depuis la programmation (les changements n'y sont pas)", :frozen_clock do
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "in", minutes: 60 }
    expect(response.parsed_body["draft"]).to include("changed_since_scheduled" => false)
    part.draft = "Nouveau titre enregistré, pas publié"
    expect(overview["draft"]).to include("changed_since_scheduled" => true)
  end

  it "donne l'état de chaque tablette du site : à jour, visiteur en cours, échec, hors ligne", :frozen_clock do
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    sha = response.parsed_body["published"]["sha"]
    create(:kiosk, site: site, name: "A").report_display!(applied: "0" * 16, busy: false, releases: [ sha ])
    create(:kiosk, site: site, name: "B").report_display!(applied: "0" * 16, busy: true, releases: [])
    create(:kiosk, site: site, name: "C").report_display!(applied: "0" * 16, busy: false, failed: "1" * 16, releases: [])
    create(:kiosk, site: site, name: "D", last_seen_at: 2.hours.ago)
    states = overview["kiosks"].to_h { |k| [ k["name"], k["state"] ] }
    expect(states).to eq("A" => "up_to_date", "B" => "busy", "C" => "failed", "D" => "offline")
    expect(overview["kiosks"].first.keys).to contain_exactly("id", "name", "state", "applied_at", "last_seen_at")
  end

  it "publie la version programmée telle quelle, tout de suite (« Publier maintenant » du bandeau, M6)", :frozen_clock do
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "in", minutes: 120 }
    scheduled = response.parsed_body["scheduled"]
    part.draft = "changé après la programmation"
    patch "/app/admin/kiosk_releases/#{scheduled['id']}", params: { when: "now" }
    expect(response.parsed_body).to include("scheduled" => nil)
    expect(response.parsed_body["published"]).to include("id" => scheduled["id"], "sha" => scheduled["sha"])
  end

  it "propose un créneau et refuse de modifier une version déjà publiée (409)" do
    expect(overview["suggestion"]).to include("basis" => "default")
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    published = response.parsed_body["published"]
    patch "/app/admin/kiosk_releases/#{published['id']}", params: { when: "in", minutes: 30 }
    expect(response).to have_http_status(:conflict)
  end

  it "404 neutre pour un site ou une version d'une autre entité" do
    other = create(:site, tenants: [ globex ])
    get "/app/admin/kiosk_releases", params: { site: other.public_id }
    expect(response).to have_http_status(:not_found)
    foreign = with_tenant(globex) { create(:kiosk_release, site: other, state: "scheduled", publish_at: 1.hour.from_now) }
    delete "/app/admin/kiosk_releases/#{foreign.public_id}"
    expect(response).to have_http_status(:not_found)
    expect(foreign.reload.state).to eq("scheduled")
  end

  # Verdict du geste lot 4 (02/12 21h06) : retour arrière promis par le plan (« retour arrière en un geste », copie
  # republiée, rien d'écrasé).
  it "revient à une version précédente : copie republiée sous un nouveau numéro, brouillon et historique intacts", :frozen_clock do
    travel_to zone.local(2026, 12, 2, 18, 0)
    part.draft = "v1"
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    v1 = response.parsed_body["published"]
    v1_published_at = zone.local(2026, 12, 2, 18, 0).utc.iso8601
    travel 5.minutes
    part.draft = "v2"
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "in", minutes: 60 } # programmée en attente
    travel 1.minute

    post "/app/admin/kiosk_releases/#{v1['id']}/restore"
    expect(response).to have_http_status(:created)
    body = response.parsed_body
    expect(body["published"]).to include("number" => 4, "sha" => v1["sha"])
    expect(body["scheduled"]).to be_nil # la programmée est remplacée, comme pour toute publication
    expect(body["draft"]["changed_since_published"]).to be(true) # le brouillon (v2) n'est pas touché
    states = with_tenant(acme) { KioskRelease.order(:number).pluck(:number, :state) }
    expect(states).to eq([ [ 1, "superseded" ], [ 2, "superseded" ], [ 3, "cancelled" ], [ 4, "published" ] ])
    event = with_tenant(acme) { AuditEvent.where(action: "kiosk_release.published").order(:id).last }
    expect(event.after_data).to include("origin" => "restore", "number" => 4,
                                      "restored" => { "number" => 1, "published_at" => v1_published_at })
    expect(event.after_data).not_to have_key("from")
  end

  it "refuse de republier la version en vigueur ou une version jamais servie (409), sans rien créer" do
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    current = response.parsed_body["published"]["id"]
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "in", minutes: 30 }
    scheduled = response.parsed_body["scheduled"]["id"]
    [ current, scheduled ].each do |id|
      post "/app/admin/kiosk_releases/#{id}/restore"
      expect(response).to have_http_status(:conflict)
    end
    expect(with_tenant(acme) { KioskRelease.count }).to eq(2)
  end

  it "montre une programmée échue comme publiée, même sans tâche de fond (verdict du geste, mineur)", :frozen_clock do
    travel_to zone.local(2026, 12, 2, 18, 0)
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "in", minutes: 2 }
    travel 3.minutes
    expect(overview).to include("scheduled" => nil)
    expect(overview["published"]).to include("number" => 1, "state" => "published")
  end

  # Décision Axionyx 23h03 (bloquant E6 ↔ G3) : l'overview ne lit le brouillon que par preview (lecture pure) ; freeze!
  # (écriture : versions figées des parts, journal) n'est appelé qu'à la publication.
  describe "contrat des parts : preview (lecture) et freeze! (écriture)" do
    let(:writing) do
      Module.new do
        class << self
          attr_accessor :frozen, :broken
        end
        self.frozen = 0
        def self.preview(_site_tenant)
          raise ArgumentError, "brouillon invalide" if broken

          { "v" => 1 }
        end

        def self.served_now(_site_tenant) = { "v" => 0 }

        def self.freeze!(site_tenant)
          self.frozen += 1
          Seuil::Audit.record("kiosk_layout.updated", actor: nil, after: { "frozen" => frozen }) # une écriture réelle
          preview(site_tenant)
        end
        def self.serve(_part, _site_tenant) = {}
        def self.check(_site_tenant) = broken ? [ "à corriger" ] : []
      end
    end

    before { KioskPublication.register(:writing, writing) }
    after { KioskPublication.unregister(:writing) }

    def rows
      connection = ActiveRecord::Base.connection
      connection.tables.sort.to_h { |table| [ table, connection.select_value("SELECT COUNT(*) FROM #{connection.quote_table_name(table)}").to_i ] }
    end

    it "afficher le Studio 3 fois ne crée AUCUNE ligne (aucune table) et n'appelle jamais freeze!" do
      overview # première lecture : sessions, jetons… déjà en place
      before = rows
      3.times { expect(overview["draft"]).to include("changed_since_published" => true, "preview_failed" => []) }
      expect(writing.frozen).to eq(0)
      expect(rows.select { |table, count| count != before[table] }).to eq({})
      post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
      expect(writing.frozen).to eq(1) # la publication, elle, fige
      expect(overview["draft"]).to include("changed_since_published" => false)
      expect(writing.frozen).to eq(1)
    end

    it "brouillon invalide : 200 avec l'erreur comme donnée, jamais 500 ; publication refusée (422)" do
      writing.broken = true
      get "/app/admin/kiosk_releases", params: { site: site.public_id }
      expect(response).to have_http_status(:ok)
      draft = response.parsed_body["draft"]
      expect(draft["preview_failed"]).to eq([ "writing" ])
      expect(draft["problems"]["writing"]).to include(a_string_including("« writing »"), "à corriger")
      expect(draft["changed_since_published"]).to be(true)
      post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(writing.frozen).to eq(0)
    end
  end

  # Décision 23h46 : couleurs de l'ENTITÉ (écran Entité) changées alors qu'un site n'a pas encore de version : la n°1
  # fige d'abord l'existant ; la tablette ne change qu'à la publication.
  it "couleur de l'entité enregistrée : version n°1 figée avec l'ancienne, tablette inchangée jusqu'à « Publier »" do
    KioskPublication.unregister(:demo)
    st = site.site_tenant_for(acme)
    old = st.theme[:colors]["primary"]
    patch "/app/admin/tenant", params: { tenant: { colors: { primary: "#1a56a0" } } }, as: :json
    expect(response).to have_http_status(:ok)
    with_tenant(acme) do
      expect(KioskRelease.sole.number).to eq(1)
      expect(KioskPublication.serve(st).dig(:frozen_colors, "theme_colors", "primary")).to eq(old) # tel que servi (01h49)
      expect(KioskPublication.serve(st)).not_to have_key(:appearance)
    end
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    expect(with_tenant(acme) { KioskPublication.serve(st.reload).dig(:appearance, "layout", "theme", "primary") }).to eq("#1a56a0")
  end
end
