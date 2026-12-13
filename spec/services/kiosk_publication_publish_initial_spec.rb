# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261202233004_publish_initial_kiosk_releases")

# Exigences couvertes : V2-18 E1 (enregistrer n'est pas publier), décision Axionyx du 02/12 23h46 (MAJEUR du regeste du
# lot 4) : la migration de bascule fige la version n°1 depuis les réglages EN SERVICE (aucun changement visible) ;
# ensuite une couleur enregistrée ne change la tablette qu'à la publication, y compris pour une entité restée sans
# version (la n°1 est figée AVANT l'enregistrement).
RSpec.describe KioskPublication, ".publish_initial!" do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#ffd100" }) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }

  # Couleur servie : mise en page publiée par un humain, ou couleurs figées telles qu'avant (bascule, complétion).
  def served_primary(target = site_tenant)
    served = described_class.serve(target)
    served.dig(:appearance, "layout", "theme", "primary") || served.dig(:frozen_colors, "theme_colors", "primary")
  end

  it "migration : n°1 = l'existant tel que servi (couleur, AUCUNE variante : décision 01h49), journalisée, idempotente" do
    site_tenant
    expect { PublishInitialKioskReleases.new.up }.to change { with_tenant(acme) { KioskRelease.count } }.from(0).to(1)
    with_tenant(acme) do
      release = KioskRelease.sole
      expect(release).to have_attributes(number: 1, state: "published", author: nil)
      expect(served_primary).to eq("#ffd100")
      expect(described_class.serve(site_tenant)).not_to have_key(:appearance)
      expect(AuditEvent.where(action: "kiosk_release.published").sole.after_data).to include("origin" => "initial", "number" => 1)
      # Sans utilisateur (migration, tâche) : « système ».
      expect(AuditEvent.where(action: "kiosk_release.published").sole).to have_attributes(actor_label: "system", actor_type: nil)
    end
    expect { PublishInitialKioskReleases.new.up }.not_to(change { with_tenant(acme) { KioskRelease.count } })
  end

  it "couleur enregistrée sur une entité sans version : la tablette garde l'existant jusqu'à « Publier »" do
    site_tenant.update_settings!("colors" => { "primary" => "#1a56a0" })
    with_tenant(acme) do
      expect(KioskRelease.sole.number).to eq(1)
      expect(served_primary).to eq("#ffd100") # tablette inchangée
      expect(described_class.preview(site_tenant)[:snapshot].dig("parts", "appearance", "layout", "theme", "primary")).to eq("#1a56a0")
      described_class.publish!(site_tenant, author: nil)
      expect(served_primary).to eq("#1a56a0")
      expect(described_class.serve(site_tenant)[:appearance]).to include("primary_dark" => "#5d99e5")
    end
  end

  it "une seconde couleur enregistrée ne refige rien : seul le brouillon change" do
    site_tenant.update_settings!("colors" => { "primary" => "#1a56a0" })
    site_tenant.reload.update_settings!("colors" => { "primary" => "#7a1f1f" })
    with_tenant(acme) do
      expect(KioskRelease.count).to eq(1)
      expect(served_primary).to eq("#ffd100")
    end
  end

  # Regeste f64f18b8, point 4 : copie de réglages (ADM-15) vers un site dont la version en vigueur a été
  # publiée AVANT que la part apparence soit branchée (aucune part) : la couleur ne doit pas passer sans publication.
  describe "version en vigueur sans la part apparence" do
    let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }
    let(:hall_tenant) { hall.site_tenant_for(acme) }
    let(:source) do
      site_tenant.tap { |st| st.update_settings!("colors" => { "primary" => "#b45309" }) }
    end

    before do
      with_tenant(acme) do
        KioskRelease.create!(site: hall, number: 2, snapshot: { "schema" => KioskRelease::SCHEMA, "parts" => {} },
                             state: "published", publish_at: 1.hour.ago, published_at: 1.hour.ago)
      end
    end

    def hall_primary = with_tenant(acme) { served_primary(hall_tenant) }

    it "copie des couleurs : la version est d'abord complétée avec l'existant ; la tablette change à « Publier »" do
      expect(hall_primary).to be_nil # avant : apparence lue en direct (le défaut)
      SiteSettingsCopy.new(source: source, target: hall_tenant, groups: %w[colors]).apply!
      with_tenant(acme) do
        expect(KioskRelease.where(site: hall).order(:number).pluck(:number, :state)).to eq([ [ 2, "superseded" ], [ 3, "published" ] ])
        expect(KioskRelease.find_by!(site: hall, number: 3).snapshot["parts"].keys).to include("appearance")
        expect(AuditEvent.where(action: "kiosk_release.published").last.after_data).to include("origin" => "completed", "number" => 3)
      end
      expect(hall_primary).to eq("#ffd100") # couleur de l'entité en service, figée
      with_tenant(acme) { described_class.publish!(hall_tenant.reload, author: nil) }
      expect(hall_primary).to eq("#b45309")
    end

    # Revue 99e33792 (MAJEUR, décision Axionyx 01h28) : la part manquante est figée depuis ce que la tablette SERT, jamais
    # depuis le brouillon : une mise en page en brouillon ne passe pas par une simple copie de couleur.
    it "brouillon de mise en page modifié + copie de couleur : la tablette garde l'ancienne mise en page jusqu'à « Publier »" do
      served_template = -> { with_tenant(acme) { described_class.serve(hall_tenant).dig(:appearance, "layout", "orientations", "landscape", "template") } }
      # n+1 complétée : aucune mise en page servie (gabarit d'origine de la tablette), jamais le brouillon
      with_tenant(acme) do
        draft = KioskLayoutDocument.from_theme(hall_tenant).deep_dup
        draft["orientations"]["landscape"] = draft["orientations"]["portrait"].deep_dup # gabarit « stack » en paysage
        KioskLayout.create!(site: hall, document: draft)
      end
      SiteSettingsCopy.new(source: source, target: hall_tenant, groups: %w[colors]).apply!
      expect(served_template.call).to be_nil
      expect(hall_primary).to eq("#ffd100")
      with_tenant(acme) { described_class.publish!(hall_tenant.reload, author: nil) }
      expect(served_template.call).to eq("stack")
    end
  end
end
