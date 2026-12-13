# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : INT-01, INT-02, INT-05, SECU-03 (jamais un système simulé en production ; G5 Axionyx du 14/11
# 10h10, revue Axionyx de 75b7118) : en production, le factice est refusé au démarrage pour TOUS les domaines,
# l'annuaire factice compris (mots de passe versionnés) ; sans réglage, annuaire, contrôle d'accès et intranet sont
# « none » (non reliés), un comportement explicite et visible : aucune connexion par l'annuaire ni synchronisation
# (jamais une désactivation en masse), aucun badge proposé ni émis, rien de publié ; le choix « fake » d'une entité est
# ignoré en production.
RSpec.describe "Adaptateurs non reliés (« none ») en production", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  def production_safe
    %i[directory access_control intranet sms teams mailbox].index_with("none").merge(wifi: "daily_passphrase", printing: "browser", messaging: "smtp")
  end

  def with_adapter(domain, name)
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, domain).and_return(name)
  end

  it "refuse le démarrage en production si UN domaine quelconque est sur fake, en nommant la variable" do
    Seuil::Adapters::DOMAINS.each do |domain|
      allow(Seuil.config).to receive(:dig).and_call_original
      production_safe.each { |other, name| allow(Seuil.config).to receive(:dig).with(:adapters, other).and_return(name) }
      allow(Seuil.config).to receive(:dig).with(:adapters, domain).and_return("fake")
      expect { Seuil::Adapters.production_guard!(production: true) }
        .to raise_error(Seuil::Adapters::FakeInProduction, /SEUIL_#{domain.to_s.upcase}_ADAPTER=fake refusé en production/)
    end
  end

  it "refuse de démarrer en production avec un adaptateur absent ou inconnu, avec un message clair" do
    allow(Seuil.config).to receive(:dig).and_call_original
    Seuil::Adapters::DOMAINS.each { |other| allow(Seuil.config).to receive(:dig).with(:adapters, other).and_return(Seuil::Adapters.name_for(other)) }
    %i[directory access_control intranet sms teams mailbox].each { |d| allow(Seuil.config).to receive(:dig).with(:adapters, d).and_return("none") }
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("daily_passphrase")
    allow(Seuil.config).to receive(:dig).with(:adapters, :printing).and_return("browser")
    allow(Seuil.config).to receive(:dig).with(:adapters, :messaging).and_return("smtp")
    expect { Seuil::Adapters.production_guard!(production: true, demo: false) }.not_to raise_error
    allow(Seuil.config).to receive(:dig).with(:adapters, :wifi).and_return("none")
    expect { Seuil::Adapters.production_guard!(production: true, demo: false) }
      .to raise_error(Seuil::Adapters::FakeInProduction, /SEUIL_WIFI_ADAPTER=none inconnu en production/)
  end

  it "rend chaque domaine sans réel « non relié » (mode none), jamais présenté comme réel ni simulé" do
    %i[directory access_control intranet].each do |domain|
      adapter = Seuil::Adapters.for(domain, name: "none")
      expect([ domain, adapter.mode, adapter.simulated? ]).to eq([ domain, "none", false ])
    end
    expect(Seuil::Adapters::Directory::None.new.authenticate("b.keller", "acme-demo-password")).to be_nil
  end

  it "saute la synchronisation sans annuaire relié : aucune désactivation, aucune alerte" do
    user = create(:user, login: "d.favre", source: "ldap", active: true)
    result = CrossTenant::DirectorySync.run(directory: Seuil::Adapters::Directory::None.new)
    expect([ result.status, result.reason ]).to eq(%i[skipped unlinked])
    expect(user.reload).to be_active
  end

  it "ne propose ni n'émet aucun badge sans contrôle d'accès relié, et le dit à la réception" do
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true).to_h)
    with_adapter(:access_control, "none")
    check_in = with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: create(:visitor_type, :contractor), status: "arrived")
      create(:check_in, visit: visit, site: site, arrived_at: Time.current, visitor: create(:visitor))
    end
    with_tenant(acme) do
      expect(BadgeLifecycle.auto_issue!(check_in)).to be_nil
      expect { BadgeLifecycle.issue!(check_in) }.to raise_error(ArgumentError, "contrôle d'accès non relié")
      expect(Badge.count).to eq(0)
    end
  end

  it "ne publie rien sur un intranet non relié" do
    visit = with_tenant(acme) { create(:visit, site: site, announce: true, scheduled_at: 2.days.from_now) }
    with_tenant(acme) { IntranetAnnouncements.sync!(visit, adapter: Seuil::Adapters::Intranet::None.new) }
    expect(visit.reload.intranet_published_at).to be_nil
  end

  it "ignore en production le choix « fake » d'une entité" do
    tenant = Tenant.new(settings: { "adapters" => { "directory" => "fake" } })
    allow(Rails.env).to receive(:production?).and_return(true)
    with_adapter(:directory, "ldap")
    expect(Seuil::Adapters.name_for(:directory, tenant: tenant)).to eq("ldap")
  end

  it "refuse réellement de démarrer en production avec l'annuaire factice, et démarre sans réglage (none)" do
    env = ProductionAdapters::ENV_NONE.merge("RAILS_ENV" => "production", "SECRET_KEY_BASE_DUMMY" => "1")
    output, status = Open3.capture2e(env.merge("SEUIL_DIRECTORY_ADAPTER" => "fake"), "bin/rails", "runner", "puts :demarre")
    expect(status.success?).to be(false)
    expect(output).to include("SEUIL_DIRECTORY_ADAPTER=fake refusé en production")
    # Sans réglage (variable absente du processus) : « none ».
    unset = %w[SEUIL_DIRECTORY_ADAPTER SEUIL_ACCESS_CONTROL_ADAPTER SEUIL_INTRANET_ADAPTER].to_h { |key| [ key, nil ] }
    output, status = Open3.capture2e(env.merge(unset), "bin/rails", "runner", "puts Seuil::Adapters.name_for(:directory)")
    expect([ status.success?, output ]).to match([ true, include("none") ])
  end
end
