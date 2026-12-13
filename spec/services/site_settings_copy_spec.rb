# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-15 (copier les paramètres d'un site vers un autre : tout réglage du site est copiable ou
# exclu nommément) ; VIS-14 (rappel la veille) et REC-09 (alerte de dépassement) copiés avec le groupe « notifications ».
RSpec.describe SiteSettingsCopy do
  let(:acme) { create(:tenant, :acme) }
  let(:geneve) { create(:site, name: "Acme — Genève", tenants: [ acme ]) }
  let(:lausanne) { create(:site, name: "Acme — Lausanne", tenants: [ acme ]) }

  # Garde : un réglage ajouté à SiteSettings (vagues 3 à 7) doit entrer dans un groupe de copie ou dans EXCLUDED avec
  # sa raison, sinon « copier tous les groupes » laisse le site cible sur ses anciennes valeurs sans le dire.
  it "décide chaque attribut de SiteSettings : dans un groupe, ou exclu nommément, jamais les deux" do
    grouped = described_class::GROUPS.values.flatten
    attributes = SiteSettings.attribute_names
    expect(grouped.tally.select { |_, n| n > 1 }).to be_empty
    expect(grouped & described_class::EXCLUDED.keys).to be_empty
    missing = attributes - grouped - described_class::EXCLUDED.keys
    expect(missing).to be_empty, "réglage(s) de SiteSettings ni copié(s) ni exclu(s) dans SiteSettingsCopy : #{missing.join(', ')}"
    expect(grouped + described_class::EXCLUDED.keys - attributes).to be_empty
    expect(SiteSettings.new.to_h.keys).to match_array(attributes) # to_h écrit tout attribut (sinon la copie le perd)
  end

  # L'écran (SiteSettingsCopy.vue) propose les mêmes groupes et rattache chaque clé à son groupe.
  it "propose à l'écran les mêmes groupes que le serveur" do
    vue = Rails.root.join("app/frontend/app/components/SiteSettingsCopy.vue").read
    screen_groups = vue[/const GROUPS = \[(.*?)\] as const/m, 1].scan(/"([a-z_]+)"/).flatten
    key_group = vue[/const KEY_GROUP: Record<string, string> = \{(.*?)\};/m, 1].scan(/(\w+): "(\w+)"/).to_h
    expect(screen_groups).to match_array(described_class::GROUPS.keys)
    expected = described_class::GROUPS.flat_map { |group, keys| keys.map { |key| [ key, group ] } }.to_h
                                      .merge(SiteTenant::THEME_ASSETS.keys.to_h { |kind| [ kind.to_s, "theme" ] })
                                      .merge(described_class::BUILDING.flat_map { |group, fields| fields.map { |f| [ f, group ] } }.to_h)
    expect(key_group).to eq(expected)
    %w[fr de en].each do |locale|
      labels = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "admin", "copy", "groups")
      expect(labels.keys).to match_array(described_class::GROUPS.keys)
    end
  end

  it "copie le rappel de la veille, l'alerte de dépassement et la relance des colis (OPT-01) avec le groupe « notifications »" do
    source = geneve.site_tenant_for(acme)
    target = lausanne.site_tenant_for(acme)
    source.update_settings!("reminder_enabled" => false, "reminder_at" => "15:30", "overstay_alert" => false, "overstay_margin_min" => 90,
                            "parcel_reminder_hours" => 48)
    copy = described_class.new(source: source, target: target, groups: %w[notifications])
    expect(copy.changes.keys).to contain_exactly("reminder_enabled", "reminder_at", "overstay_alert", "overstay_margin_min",
                                               "parcel_reminder_hours")
    with_tenant(acme) { copy.apply! }
    expect(target.reload.site_settings.to_h).to include("reminder_enabled" => false, "reminder_at" => "15:30",
                                                         "overstay_alert" => false, "overstay_margin_min" => 90,
                                                         "parcel_reminder_hours" => 48)
  end

  it "copie l'activation de la présence des employés (OPT-02) avec le groupe « kiosk », comme le mode attendus seulement" do
    source = geneve.site_tenant_for(acme)
    target = lausanne.site_tenant_for(acme)
    source.update_settings!("expected_only" => true, "employee_presence" => true)
    copy = described_class.new(source: source, target: target, groups: %w[kiosk])
    expect(copy.changes.keys).to contain_exactly("expected_only", "employee_presence")
    with_tenant(acme) { copy.apply! }
    expect(target.reload.site_settings.to_h).to include("expected_only" => true, "employee_presence" => true)
  end

  # Plan l.101 : « réglages de départ automatique » copiés ; réglage du BÂTIMENT, donc seulement par l'entité qui le gère.
  describe "heure du départ automatique (groupe « departure »)" do
    let(:globex) { create(:tenant, :globex) }

    before do
      geneve.update!(auto_checkout_at: "18:30")
      lausanne.update!(auto_checkout_at: "20:00")
    end

    it "la copie quand l'entité gère le bâtiment cible, journalisé" do
      copy = described_class.new(source: geneve.site_tenant_for(acme), target: lausanne.site_tenant_for(acme), groups: %w[departure],
                                 manage_building: true)
      expect(copy.changes).to eq("auto_checkout_at" => { "from" => "20:00", "to" => "18:30" })
      with_tenant(acme) { copy.apply! }
      expect(lausanne.reload.auto_checkout_at.strftime("%H:%M")).to eq("18:30")
      expect(with_tenant(acme) { AuditEvent.where(action: "site.updated").last.after_data }).to include("fields" => [ "auto_checkout_at" ])
    end

    # Effet réel (REC-08) : la tâche du soir fait partir les présents du site cible à l'heure COPIÉE.
    it "fait partir les présents du site cible à l'heure copiée (AutoCheckout)" do
      zone = ActiveSupport::TimeZone[lausanne.time_zone]
      day = zone.now.to_date - 1
      check_in = with_tenant(acme) do
        visit = create(:visit, site: lausanne, status: "arrived", scheduled_at: zone.local(day.year, day.month, day.day, 14))
        visitor = create(:visitor)
        create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
        create(:check_in, visit: visit, visitor: visitor, site: lausanne, arrived_at: zone.local(day.year, day.month, day.day, 14))
      end
      with_tenant(acme) do
        described_class.new(source: geneve.site_tenant_for(acme), target: lausanne.site_tenant_for(acme), groups: %w[departure],
                            manage_building: true).apply!
        AutoCheckout.run!(now: zone.local(day.year, day.month, day.day, 18, 35))
        expect(check_in.reload.left_at).to eq(zone.local(day.year, day.month, day.day, 18, 30))
      end
    end

    it "la refuse quand le bâtiment cible est géré par une autre entité" do
      expect do
        described_class.new(source: geneve.site_tenant_for(acme), target: lausanne.site_tenant_for(acme), groups: %w[departure texts])
      end.to raise_error(described_class::Invalid)
      expect(lausanne.reload.auto_checkout_at.strftime("%H:%M")).to eq("20:00")
    end
  end
end
