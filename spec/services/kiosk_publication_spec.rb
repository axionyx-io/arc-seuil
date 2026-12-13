# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 (enregistrer n'est pas publier ; maintenant / dans N minutes / à une heure ; jamais au
# milieu d'un visiteur côté serveur ; journal), contrat du jumeau et de la publication (parts, version du visiteur).
RSpec.describe KioskPublication do
  # Part de test : le « brouillon » est une variable du module ; la tablette reçoit { "demo_title" => … }.
  let(:demo_part) do
    Module.new do
      class << self
        attr_accessor :draft, :problems
      end
      def self.preview(_site_tenant) = { "title" => draft }
      def self.served_now(_site_tenant) = { "title" => "en service" }
      def self.freeze!(site_tenant) = preview(site_tenant)
      def self.serve(part, _site_tenant) = { demo_title: part["title"] }
      def self.check(_site_tenant) = Array(problems)
    end
  end
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:author) { with_tenant(acme) { create(:user) } }

  before do
    demo_part.draft = "Bienvenue v1"
    described_class.register(:demo, demo_part)
  end

  after { described_class.unregister(:demo) }

  def publish(at: nil, now: Time.current)
    described_class.publish!(site_tenant, author: author, at: at, now: now)
  end

  def audit_actions
    with_tenant(acme) { AuditEvent.where("action LIKE 'kiosk_release.%'").order(:id).pluck(:action) }
  end

  # Contrat des parts (décision 23h03) : preview obligatoire ; freeze! (ou l'ancien snapshot, transition) aussi.
  it "refuse une part incomplète (preview, freeze!, serve, check, served_now)" do
    expect { described_class.register(:broken, Module.new { def self.snapshot(_) = {} }) }.to raise_error(ArgumentError, /preview/)
    no_freeze = Module.new do
      def self.preview(_) = {}
      def self.serve(_, _) = {}
      def self.check(_) = []
      def self.served_now(_) = {}
    end
    expect { described_class.register(:broken, no_freeze) }.to raise_error(ArgumentError, /freeze!/)
    no_served = Module.new do
      def self.preview(_) = {}
      def self.freeze!(_) = {}
      def self.serve(_, _) = {}
      def self.check(_) = []
    end
    expect { described_class.register(:broken, no_served) }.to raise_error(ArgumentError, /served_now/)
    expect(described_class.registered?(:broken)).to be(false)
  end

  it "ne sert rien tant que rien n'est publié : lecture directe (part nil)" do
    expect(described_class.part(:demo, site_tenant)).to be_nil
    expect(described_class.serve(site_tenant)).to eq({})
  end

  it "fige le brouillon à la publication : l'enregistrement suivant ne change pas la version servie", :frozen_clock do
    release = publish
    expect(release).to have_attributes(state: "published", number: 1, publish_at: Time.current)
    expect(release).to be_intact
    demo_part.draft = "Bienvenue v2 (brouillon enregistré)"
    expect(described_class.part(:demo, site_tenant)).to eq("title" => "Bienvenue v1")
    expect(described_class.serve(site_tenant).slice(:demo_title)).to eq(demo_title: "Bienvenue v1") # autres parts déclarées : hors sujet
    expect(audit_actions).to eq([ "kiosk_release.published" ])
  end

  it "programme à une heure : rien avant, servie à l'heure dite sans attendre la tâche, puis journalisée par elle", :frozen_clock do
    publish
    demo_part.draft = "Bienvenue du soir"
    at = 10.minutes.from_now
    scheduled = publish(at: at)
    expect(scheduled).to have_attributes(state: "scheduled", publish_at: at)
    expect(described_class.part(:demo, site_tenant)).to eq("title" => "Bienvenue v1")
    travel 10.minutes
    expect(described_class.part(:demo, site_tenant)).to eq("title" => "Bienvenue du soir") # calculée, pas basculée
    KioskReleaseTickJob.perform_now
    expect(scheduled.reload).to have_attributes(state: "published", published_at: at)
    expect(with_tenant(acme) { KioskRelease.find_by!(number: 1) }).to have_attributes(state: "superseded", superseded_at: at)
    expect(audit_actions).to eq(%w[kiosk_release.published kiosk_release.scheduled kiosk_release.published])
    KioskReleaseTickJob.perform_now # idempotente
    expect(audit_actions.size).to eq(3)
  end

  it "remplace une version déjà programmée par la nouvelle (au plus une programmée)", :frozen_clock do
    first = publish(at: 2.hours.from_now)
    demo_part.draft = "Version corrigée"
    second = publish(at: 3.hours.from_now)
    expect(first.reload).to have_attributes(state: "cancelled", cancelled_by: author)
    expect(second).to be_scheduled
    expect(with_tenant(acme) { KioskRelease.where(state: "scheduled").count }).to eq(1)
  end

  it "modifie l'heure ou annule une version programmée, jamais une version déjà servie", :frozen_clock do
    scheduled = publish(at: 1.hour.from_now)
    described_class.reschedule!(scheduled, at: 4.hours.from_now, by: author)
    expect(scheduled.reload.publish_at).to eq(4.hours.from_now)
    described_class.cancel!(scheduled, by: author)
    expect(scheduled.reload).to have_attributes(state: "cancelled", cancelled_at: Time.current)
    expect(described_class.part(:demo, site_tenant)).to be_nil
    live = publish
    expect { described_class.cancel!(live, by: author) }.to raise_error(KioskPublication::NotScheduled)
    expect(audit_actions).to eq(%w[kiosk_release.scheduled kiosk_release.rescheduled kiosk_release.cancelled kiosk_release.published])
  end

  it "refuse de publier une part qui se dit non publiable, sans rien écrire" do
    demo_part.problems = [ "parcours sans récapitulatif" ]
    expect { publish }.to raise_error(KioskPublication::Unpublishable, /récapitulatif/)
    expect(with_tenant(acme) { KioskRelease.count }).to eq(0)
  end

  describe "version du visiteur (X-Seuil-Release)" do
    # Contrôle de code m2 : un parcours commencé AVANT la toute première publication (tablette sans version : en-tête
    # « none ») reste lu en direct pendant la fenêtre de 30 min, jamais validé sur la version publiée sous lui.
    it "première publication : un parcours commencé sans version reste en lecture directe 30 min", :frozen_clock do
      demo_part.draft = "Bienvenue v1"
      travel 1.hour
      first = publish
      demo_part.draft = "Brouillon suivant"
      travel 10.minutes
      expect(described_class.release_for(site_tenant, requested: KioskPublication::NO_RELEASE)).to be_nil
      travel 21.minutes
      expect(described_class.release_for(site_tenant, requested: KioskPublication::NO_RELEASE)).to eq(first)
      expect(described_class.release_for(site_tenant, requested: nil)).to eq(first) # lecture interne inchangée
    end

    # Contrôle de code M2 : publication, puis correction d'une faute 5 min après ; le visiteur entré sur la N-2 garde sa
    # version tant qu'elle a été remplacée il y a moins de 30 min.
    it "garde toute version remplacée depuis moins de 30 min, même après deux publications rapprochées", :frozen_clock do
      v1 = publish
      travel 1.hour
      demo_part.draft = "Bienvenue v2"
      v2 = publish
      travel 5.minutes
      demo_part.draft = "Bienvenue v3 (faute corrigée)"
      v3 = publish
      travel 1.minute
      expect(described_class.release_for(site_tenant, requested: v1.public_id)).to eq(v1)
      expect(described_class.release_for(site_tenant, requested: v2.public_id)).to eq(v2)
      travel 24.minutes # v1 remplacée par v2 il y a 30 min : plus acceptée ; v2 remplacée il y a 25 min : encore
      expect(described_class.release_for(site_tenant, requested: v1.public_id)).to eq(v3)
      expect(described_class.release_for(site_tenant, requested: v2.public_id)).to eq(v2)
      travel 5.minutes
      expect(described_class.release_for(site_tenant, requested: v2.public_id)).to eq(v3)
    end

    it "garde la version précédente pour un parcours commencé moins de 30 min avant la publication, plus ensuite", :frozen_clock do
      v1 = publish
      travel 1.hour
      demo_part.draft = "Bienvenue v2"
      v2 = publish
      travel 29.minutes
      expect(described_class.release_for(site_tenant, requested: v1.public_id)).to eq(v1)
      Current.kiosk_release = v1.public_id
      expect(described_class.part(:demo, site_tenant)).to eq("title" => "Bienvenue v1")
      travel 2.minutes
      expect(described_class.part(:demo, site_tenant)).to eq("title" => "Bienvenue v2")
      expect(described_class.release_for(site_tenant, requested: v2.public_id)).to eq(v2)
    ensure
      Current.kiosk_release = nil
    end

    it "ignore un identifiant inconnu, d'un autre site ou d'une autre entité (version effective)", :frozen_clock do
      publish
      other_site = create(:site, tenants: [ acme ])
      foreign = described_class.publish!(other_site.site_tenant_for(acme), author: author)
      globex = create(:tenant, :globex)
      globex_release = described_class.publish!(create(:site, tenants: [ globex ]).site_tenant_for(globex), author: nil)
      [ foreign.public_id, globex_release.public_id, SecureRandom.uuid_v7, "x" * 36 ].each do |requested|
        expect(described_class.release_for(site_tenant, requested: requested).site).to eq(site)
      end
    end
  end

  # Recontrôle eae464db (mineur) : un contrôle d'instantané qui lève est une donnée (message lisible), jamais un 500.
  it "check_snapshot qui lève : problème lisible pour la part, retour arrière refusé proprement" do
    boom = Module.new do
      def self.preview(_) = { "x" => 1 }
      def self.freeze!(_) = { "x" => 1 }
      def self.served_now(_) = { "x" => 1 }
      def self.serve(_, _) = {}
      def self.check(_) = []
      def self.check_snapshot(_) = raise(ArgumentError, "illisible")
    end
    described_class.register(:boom, boom)
    problems = described_class.snapshot_problems("parts" => { "boom" => { "x" => 1 } })
    expect(problems).to eq(boom: [ I18n.t("kiosk_publication.part_failed", part: :boom) ])
  ensure
    described_class.unregister(:boom)
  end
end
