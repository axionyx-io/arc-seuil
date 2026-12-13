# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 E1 (enregistrer ne change rien sur une tablette ouverte), E4 (à l'heure dite, la tablette
# reçoit la nouvelle version sans geste), E5 (un parcours commencé est validé sur la version vue), P6 (état par tablette
# remonté par le battement, sans donnée personnelle ; échec de chargement M16).
RSpec.describe "Kiosque : version publiée de la tablette (V2-18)" do
  let(:title_part) do
    Module.new do
      class << self
        attr_accessor :draft
      end
      def self.preview(_site_tenant) = { "title" => draft }
      def self.served_now(_site_tenant) = { "title" => "en service" }
      def self.freeze!(site_tenant) = preview(site_tenant)
      def self.serve(part, _site_tenant) = { demo_title: part["title"] }
      def self.check(_site_tenant) = []
    end
  end
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    title_part.draft = "Bienvenue v1"
    KioskPublication.register(:demo, title_part)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  after { KioskPublication.unregister(:demo) }

  def state_tenant
    get "/kiosk/state"
    response.parsed_body["tenants"].sole
  end

  def beat(**body)
    post "/kiosk/heartbeat", params: body.to_json, headers: { "CONTENT_TYPE" => "application/json" }
    response.parsed_body["config_version"]
  end

  it "ne sert aucune version tant que rien n'est publié (comportement d'avant)" do
    expect(state_tenant).to include("release" => nil)
    expect(state_tenant).not_to have_key("demo_title")
  end

  it "enregistrer le brouillon ne change ni l'empreinte ni la tablette ; publier, si", :frozen_clock do
    KioskPublication.publish!(site_tenant, author: nil)
    before = beat
    title_part.draft = "Bienvenue v2 (enregistré, pas publié)"
    expect(beat).to eq(before)
    expect(state_tenant["demo_title"]).to eq("Bienvenue v1")
    release = KioskPublication.publish!(site_tenant, author: nil)
    expect(beat).not_to eq(before)
    expect(state_tenant).to include("demo_title" => "Bienvenue v2 (enregistré, pas publié)",
                                    "release" => { "id" => release.public_id, "sha" => release.short_sha })
  end

  it "bascule à l'heure programmée, sans geste ni tâche, au battement qui suit", :frozen_clock do
    KioskPublication.publish!(site_tenant, author: nil)
    title_part.draft = "Bienvenue du soir"
    KioskPublication.publish!(site_tenant, author: nil, at: 10.minutes.from_now)
    before = beat
    travel 9.minutes
    expect(beat).to eq(before)
    travel 1.minute
    expect(beat).not_to eq(before)
    expect(state_tenant["demo_title"]).to eq("Bienvenue du soir")
  end

  it "valide la suite d'un parcours sur la version que le visiteur a vue (en-tête X-Seuil-Release)", :frozen_clock do
    v1 = KioskPublication.publish!(site_tenant, author: nil)
    title_part.draft = "Bienvenue v2"
    KioskPublication.publish!(site_tenant, author: nil)
    seen = nil
    allow(KioskPublication).to receive(:serve).and_wrap_original do |original, *args, **kwargs|
      seen = KioskPublication.part(:demo, site_tenant)
      original.call(*args, **kwargs)
    end
    get "/kiosk/state", headers: { "X-Seuil-Release" => v1.public_id }
    expect(seen).to eq("title" => "Bienvenue v1")
    get "/kiosk/state", headers: { "X-Seuil-Release" => "pas-une-version" }
    expect(seen).to eq("title" => "Bienvenue v2")
  end

  it "garde par tablette la version affichée, le visiteur en cours et l'échec de chargement, sans rien de personnel", :frozen_clock do
    applied = beat
    beat(applied: applied, busy: true)
    expect(kiosk.reload).to have_attributes(applied_config_version: applied, applied_at: Time.current, busy_since: Time.current)
    travel 30.seconds
    beat(applied: applied, busy: true, failed: "0123456789abcdef")
    expect(kiosk.reload).to have_attributes(busy_since: 30.seconds.ago, failed_config_version: "0123456789abcdef")
    beat(applied: "0123456789abcdef", busy: false)
    expect(kiosk.reload).to have_attributes(applied_config_version: "0123456789abcdef", busy_since: nil, failed_config_version: nil)
    beat(applied: "<script>", busy: "oui", failed: "x" * 400)
    expect(kiosk.reload).to have_attributes(applied_config_version: "0123456789abcdef", failed_config_version: nil)
  end

  it "accepte encore le battement d'une tablette d'avant (sans corps)" do
    post "/kiosk/heartbeat"
    expect(response.parsed_body["ok"]).to be(true)
    expect(kiosk.reload).to be_online
  end

  # Décision Axionyx 03/12 01h49 (revue ac559e84) : « rien ne change à l'écran » PRIME. La bascule et la complétion
  # servent EXACTEMENT le GET d'avant (pas de clé appearance, donc pas de variante sombre du bouton) ; la variante n'arrive
  # qu'avec une publication faite par un humain. Couleurs de la démo (jaune #ffd100 : variante claire #b09000).
  describe "couleurs figées sans variante (bascule, complétion)" do
    let(:acme) { create(:tenant, :acme, colors: { "primary" => "#ffd100", "accent" => "#00695c" }) }

    def tablet_json = state_tenant.except("release")

    it "n°1 de bascule et version complétée : JSON du GET identique à celui d'avant ; publication humaine : variante" do
      KioskPublication.unregister(:demo) # seule la part apparence, comme en service
      before = tablet_json
      expect(before).not_to have_key("appearance")
      KioskPublication.publish_initial!(site_tenant)
      expect(tablet_json).to eq(before)
      site_tenant.reload.update_settings!("colors" => { "primary" => "#1a56a0" }) # brouillon seulement
      expect(tablet_json).to eq(before)
      with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) }
      expect(state_tenant["appearance"]).to include("primary_dark" => "#5d99e5", "primary_light" => "#1a56a0")
    end

    it "version en service publiée avant la part apparence : la complétion garde le GET identique" do
      KioskPublication.unregister(:demo)
      with_tenant(acme) do
        KioskRelease.create!(site: site, number: 1, snapshot: { "schema" => KioskRelease::SCHEMA, "parts" => {} },
                             state: "published", publish_at: 1.hour.ago, published_at: 1.hour.ago)
      end
      before = tablet_json
      site_tenant.reload.update_settings!("colors" => { "primary" => "#b45309" })
      with_tenant(acme) { expect(KioskRelease.where(site: site).maximum(:number)).to eq(2) }
      expect(tablet_json).to eq(before)
      expect(tablet_json.dig("theme", "colors", "primary")).to eq("#ffd100")
    end

    # Regeste ac559e84 (« Annexe essai », Axionyx 00h51) : de bout en bout, brouillon de mise en page DÉJÀ enregistré
    # (avec la couleur d'alors) → couleur copiée → complétion (rien ne change) → « Publier » → la tablette reçoit
    # EXACTEMENT la part de l'instantané publié, avec la couleur copiée.
    it "brouillon enregistré → complétion → Publier : GET tablette = instantané publié, couleur copiée comprise" do
      KioskPublication.unregister(:demo)
      with_tenant(acme) do
        KioskRelease.create!(site: site, number: 1, snapshot: { "schema" => KioskRelease::SCHEMA, "parts" => {} },
                             state: "published", publish_at: 1.hour.ago, published_at: 1.hour.ago)
        draft = KioskLayoutDocument.from_theme(site_tenant).deep_dup # couleur d'alors : #ffd100
        draft["orientations"]["landscape"] = draft["orientations"]["portrait"].deep_dup
        KioskLayout.create!(site: site, document: draft)
      end
      before = tablet_json
      site_tenant.reload.update_settings!("colors" => { "primary" => "#b45309" })
      expect(tablet_json).to eq(before)
      with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) }
      published = with_tenant(acme) { KioskRelease.effective(site, at: Time.current).snapshot.dig("parts", "appearance") }
      expect(state_tenant["appearance"]).to eq(published)
      expect(published.dig("layout", "theme", "primary")).to eq("#b45309")
      expect(published.dig("layout", "orientations", "landscape", "template")).to eq("stack")
    end
  end
end
