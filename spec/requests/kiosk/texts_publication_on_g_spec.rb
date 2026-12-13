# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261207160000_complete_kiosk_releases_with_texts")

# Exigences couvertes : V2 points 15 et 18, RGPD-03, KIO-05 ; rebase du lot 3 sur le lot 4 G (8a4999ac) :
# - R-G4 (contrat des parts §3, sha 561d673c) : TextsPart.served_now = ce que la tablette sert à l'instant, jamais le
#   brouillon ; une version publiée avant la part « texts » est complétée sans aucun changement visible ;
# - R-G5 (DECISIONS 03h52) : le texte d'accueil enregistré sur la FICHE du site n'atteint la tablette qu'à « Publier » ;
# - décision 23h40 (4) : l'invitation de B (installation interne) joint la confidentialité PUBLIÉE (PrivacyNotice).
RSpec.describe "Part « texts » sur le socle de G", :roles do
  let(:acme) { create(:tenant, :acme, internal_install: true, privacy_text: { "fr" => "Données gardées 30 jours." }) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue v1" } })
    end
  end

  def tablet_state
    get "/kiosk/state"
    expect(response).to have_http_status(:ok)
    response.parsed_body["tenants"].sole
  end

  def welcome = tablet_state.dig("theme", "texts", "welcome", "fr")
  def served_now = with_tenant(acme) { TextsPart.served_now(site_tenant.reload) }

  describe "served_now (R-G4)" do
    it "brouillon modifié non publié : served_now inchangé ; après « Publier » : le nouveau texte" do
      KioskPublication.publish!(site_tenant, author: nil)
      before = served_now
      expect(before.dig("site", "welcome", "fr")).to eq("Bienvenue v1")
      with_tenant(acme) do
        site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue v2" } })
        acme.update!(privacy_text: { "fr" => "Données gardées 7 jours." })
      end
      expect(served_now).to eq(before)
      KioskPublication.publish!(site_tenant.reload, author: nil)
      expect([ served_now.dig("site", "welcome", "fr"), served_now.dig("privacy", "fr") ]).to eq([ "Bienvenue v2", "Données gardées 7 jours." ])
    end

    it "version publiée AVANT la part « texts » : complétée sans changement visible (GET avant == GET après), puis le brouillon attend « Publier »" do
      with_tenant(acme) do
        KioskRelease.create!(site: site, number: 1, snapshot: { "schema" => KioskRelease::SCHEMA, "parts" => {} },
                             state: "published", publish_at: 1.hour.ago, published_at: 1.hour.ago)
      end
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
      before = tablet_state.except("release")
      CompleteKioskReleasesWithTexts.new.up
      with_tenant(acme) do
        completed = KioskRelease.order(:number).last
        # Toutes les parts manquantes (apparence de G, textes) figées telles qu'elles sont servies.
        expect([ completed.number, completed.state, completed.snapshot["parts"].keys.sort ]).to eq([ 2, "published", %w[appearance journeys texts] ]) # + part « journeys » d'E6 (assemblage V2)
        expect(completed.part(:texts).dig("site", "welcome", "fr")).to eq("Bienvenue v1")
      end
      expect(tablet_state.except("release")).to eq(before)
      expect { CompleteKioskReleasesWithTexts.new.up }.not_to(change { with_tenant(acme) { KioskRelease.count } }) # idempotente
      with_tenant(acme) { site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue v2" } }) }
      expect(welcome).to eq("Bienvenue v1")
    end
  end

  it "fiche du site (R-G5) : texte d'accueil enregistré par l'écran → tablette inchangée → « Publier » → pris" do
    KioskPublication.publish!(site_tenant, author: nil)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    expect(welcome).to eq("Bienvenue v1")
    sign_in("b.keller")
    patch "/app/admin/sites/#{site.public_id}", params: { settings: { texts: { welcome: { fr: "Bienvenue v2" } } } }, as: :json
    expect(response).to have_http_status(:ok), response.body
    expect(site_tenant.reload.site_settings.to_h.dig("texts", "welcome", "fr")).to eq("Bienvenue v2") # écrit dans le brouillon lu par la part
    expect(welcome).to eq("Bienvenue v1")
    KioskPublication.publish!(site_tenant.reload, author: nil)
    expect(welcome).to eq("Bienvenue v2")
  end

  # Décision d'Axionyx du 07/12 16h30 : ni lecture directe du brouillon, ni gel à la migration ; gel PARESSEUX au premier
  # « Enregistrer » d'un texte sur une entité/un site sans version publiée.
  describe "gel paresseux (entité/site sans version publiée)" do
    let(:participation) do
      with_tenant(acme) do
        create(:visit_visitor, visit: create(:visit, site: site, visitor_type: VisitorType.first, scheduled_at: 3.days.from_now),
                               visitor: create(:visitor, email: "m@x.example"))
      end
    end

    def invitation = with_tenant(acme) { VisitorMailer.with(visit_visitor: participation).invitation.message.text_part.decoded }
    def releases = with_tenant(acme) { KioskRelease.where(site: site).order(:number).pluck(:number, :state) }

    it "site neuf → Enregistrer la confidentialité → invitation et tablette inchangées → Publier → nouveau texte" do # rubocop:disable RSpec/MultipleExpectations -- un seul geste, de bout en bout
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
      expect(releases).to eq([])
      expect(invitation).to include("Données gardées 30 jours.") # lecture d'avant : rien n'a encore été enregistré à l'écran
      sign_in("b.keller")
      patch "/app/admin/tenant", params: { tenant: { privacy_text: { fr: "Données gardées 7 jours." } } }, as: :json
      expect(response).to have_http_status(:ok), response.body
      expect(releases).to eq([ [ 1, "published" ] ]) # n°1 figée AVANT l'enregistrement, depuis ce qui était servi
      expect(with_tenant(acme) { AuditEvent.where(action: "kiosk_release.published").sole.after_data }).to include("origin" => "initial")
      expect(invitation).to include("Données gardées 30 jours.")
      expect(invitation).not_to include("7 jours")
      expect(tablet_state.dig("privacy", "fr")).to eq("Données gardées 30 jours.")
      KioskPublication.publish!(site_tenant.reload, author: nil)
      expect(invitation).to include("Données gardées 7 jours.")
      expect(tablet_state.dig("privacy", "fr")).to eq("Données gardées 7 jours.")
    end

    it "site neuf → Enregistrer le texte d'accueil (fiche du site) → tablette inchangée ; un 2e enregistrement ne refige rien" do
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
      sign_in("b.keller")
      patch "/app/admin/sites/#{site.public_id}", params: { settings: { texts: { welcome: { fr: "Bienvenue v2" } } } }, as: :json
      expect(response).to have_http_status(:ok), response.body
      expect(releases).to eq([ [ 1, "published" ] ]) # dès le PREMIER enregistrement (rejeu idempotent, 07/12)
      expect(welcome).to eq("Bienvenue v1")
      patch "/app/admin/sites/#{site.public_id}", params: { settings: { texts: { welcome: { fr: "Bienvenue v3" } } } }, as: :json
      expect(releases).to eq([ [ 1, "published" ] ])
      expect(welcome).to eq("Bienvenue v1")
      KioskPublication.publish!(site_tenant.reload, author: nil)
      expect(welcome).to eq("Bienvenue v3")
    end

    it "site neuf → nouveau règlement enregistré à l'écran → la tablette n'en fait rien signer avant « Publier »" do
      sign_in("b.keller")
      post "/app/admin/policies", params: { policy: { kind: "internal", title_i18n: { fr: "Règles" }, body_i18n: { fr: "Casque" }, active: true } }, as: :json
      expect(response).to have_http_status(:created), response.body
      expect(releases).to eq([ [ 1, "published" ] ])
      with_tenant(acme) do
        expect(TextsPart.policies(site_tenant).count).to eq(0)
        KioskPublication.publish!(site_tenant, author: nil)
        expect(TextsPart.policies(site_tenant).pluck(:kind)).to eq(%w[internal])
      end
    end

    # Décision d'Axionyx du 07/12 20h00 (point 13) : les entrées sont servies à toutes les entités d'un site partagé ; en
    # les enregistrant, chacune fige sa n°1 (l'autre comprise), sans changer aucun contenu, et son journal le dit au nom de
    # l'administrateur qui a enregistré, avec le motif « version n°1 figée automatiquement (site partagé) ».
    it "site partagé → Enregistrer les entrées → n°1 figée chez CHAQUE entité, contenu inchangé, motif « site partagé » au journal" do
      globex = create(:tenant, :globex)
      site.site_tenants.create!(tenant: globex)
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
      served = lambda do
        get "/kiosk/state"
        response.parsed_body["tenants"].map { |t| t.except("release") }
      end
      before = served.call
      expect(before.size).to eq(2)
      sign_in("b.keller")
      patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: [ { key: "principale", name_i18n: { fr: "Entrée" }, waiting_area_i18n: { fr: "Hall neuf" } } ] } }, as: :json
      expect(response).to have_http_status(:ok), response.body
      events = [ acme, globex ].map do |tenant|
        with_tenant(tenant) do
          expect(KioskRelease.where(site: site).pluck(:number, :state)).to eq([ [ 1, "published" ] ])
          AuditEvent.where(action: "kiosk_release.published").sole
        end
      end
      expect(events.map { |e| [ e.after_data.slice("origin", "reason"), e.actor_label ] }).to all(eq([ { "origin" => "initial", "reason" => "shared_site" }, "b.keller" ]))
      expect(served.call).to eq(before) # le figeage ne change aucun contenu : le « Hall neuf » attend « Publier »
      # Libellé du motif dans le Journal (Vue) :
      expect(JSON.parse(Rails.root.join("app/frontend/locales/fr.json").read).dig("app", "audit", "values", "reason", "shared_site"))
        .to eq("version n°1 figée automatiquement (site partagé)")
    end

    it "site d'une seule entité → Enregistrer les entrées → n°1 figée sans motif « site partagé »" do
      sign_in("b.keller")
      patch "/app/admin/sites/#{site.public_id}", params: { site: { entrances: [ { key: "principale", name_i18n: { fr: "Entrée" } } ] } }, as: :json
      expect(response).to have_http_status(:ok), response.body
      expect(with_tenant(acme) { AuditEvent.where(action: "kiosk_release.published").sole.after_data }).not_to have_key("reason")
    end

    it "les seeds et la démonstration (écriture du modèle, hors écran) ne figent rien : servis comme avant" do
      with_tenant(acme) { site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue démo" } }) }
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
      expect(releases).to eq([])
      expect(welcome).to eq("Bienvenue démo")
    end
  end

  it "invitation de B (installation interne) : la confidentialité jointe est la version PUBLIÉE du site de la visite" do
    participation = with_tenant(acme) do
      create(:visit_visitor, visit: create(:visit, site: site, visitor_type: VisitorType.first, scheduled_at: 3.days.from_now),
                             visitor: create(:visitor, email: "m@x.example"))
    end
    invitation = -> { with_tenant(acme) { VisitorMailer.with(visit_visitor: participation).invitation.message.text_part.decoded } }
    KioskPublication.publish!(site_tenant, author: nil)
    with_tenant(acme) { acme.update!(privacy_text: { "fr" => "Données gardées 7 jours." }) }
    expect(invitation.call).to include("Données gardées 30 jours.")
    expect(invitation.call).not_to include("7 jours")
    KioskPublication.publish!(site_tenant.reload, author: nil)
    expect(invitation.call).to include("Données gardées 7 jours.")
  end
end
