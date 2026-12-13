# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : INT-01, NOT-05, VIS-16, SECU-03, SECU-08 (ordre d'Axionyx du 28/11, lot C) : ce que le jeu de
# démonstration montre au client après la remise à neuf.
RSpec.describe Seuil::Seeds::Showcase do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }

  def seed!(install: false) = expect { described_class.new.run(install:) }.to output(/Démo : 2 entités/).to_stdout
  def demo = Tenant.find_by!(slug: "demo")

  # INT-01 démontrable. Un « ancien collaborateur » actif de l'annuaire de démonstration ; désactivé dans
  # l'annuaire, puis « Synchroniser maintenant » (DirectorySyncJob) : désactivé dans Seuil.
  it "a un ancien collaborateur actif que la synchronisation désactive une fois désactivé dans l'annuaire" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    entry = YAML.safe_load_file(described_class::DIRECTORY).fetch("users").find { |u| u["login"] == "ancien.collaborateur" }
    expect(entry).to include("name" => "Ancien collaborateur (démonstration)")
    expect(entry["disabled"]).to be_falsy
    former = User.find_by!(login: "ancien.collaborateur")
    expect(former).to be_active

    data = YAML.safe_load_file(described_class::DIRECTORY)
    data["users"].find { |u| u["login"] == "ancien.collaborateur" }["disabled"] = true
    file = Tempfile.new([ "annuaire", ".yml" ]).tap { |f| f.write(data.to_yaml) && f.flush }
    allow(Seuil::Adapters).to receive(:for).and_wrap_original do |m, domain, **kw|
      domain.to_sym == :directory ? Seuil::Adapters::Directory::Fake.new(path: file.path) : m.call(domain, **kw)
    end
    DirectorySyncJob.perform_now(requested_by: User.find_by!(login: "demo.admin"), force: false, authorized_tenant_ids: [ demo.id ])
    expect(former.reload).not_to be_active
    expect(User.where(login: %w[demo.admin demo.hote demo.accueil]).map(&:active)).to all(be(true))
  ensure
    file&.close!
  end

  # L'annuaire OpenLDAP de la démonstration se tire du même fichier (seuil:showcase_ldif) : l'ancien
  # collaborateur y est, actif (employeeType active), membre des hôtes.
  it "tire l'annuaire OpenLDAP de démonstration du fichier du jeu, ancien collaborateur compris" do
    ldif = Seuil::Seeds::ShowcaseLdif.call
    block = ldif.split("\n\n").find { |b| b.start_with?("dn: uid=ancien.collaborateur,ou=people,dc=acme,dc=example") }
    expect(block).to include("employeeType: active", "userPassword: __USER_PASSWORD__", "mail: ancien.collaborateur@votre-entreprise.example")
    hosts = ldif.split("\n\n").find { |b| b.start_with?("dn: cn=Seuil-Hosts,ou=groups-demo,dc=acme,dc=example") }
    expect(hosts).to include("member: uid=ancien.collaborateur,ou=people,dc=acme,dc=example")
    expect(ldif.scan(/^dn: uid=/).size).to eq(YAML.safe_load_file(described_class::DIRECTORY).fetch("users").size)
  end

  # NOT-05 démontrable avec des identifiants remis : l'hôte de démonstration délègue à demo.accueil.
  it "désigne demo.accueil assistant de demo.hote (NOT-05), une seule fois" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    with_tenant(demo) do
      host = User.find_by!(login: "demo.hote")
      expect(NotificationPreference.find_by!(user: host).delegate_user.login).to eq("demo.accueil")
      expect(NotificationPreference.delegator_ids(User.find_by!(login: "demo.accueil"))).to eq([ host.id ])
      NotificationPreference.find_by!(user: host).update!(delegate_user: nil) # retiré pendant une démonstration
    end
    travel_to(zone.local(2026, 11, 12, 12, 5)) { seed! }
    expect(with_tenant(demo) { NotificationPreference.find_by!(user: User.find_by!(login: "demo.hote")).delegate_user }).to be_nil
  end

  # « Intervenant » sans approbation (VIS-01, VIS-04, VIS-11) ; l'approbation (VIS-16) se montre sur un type
  # dédié, « Prestataire avec accès sensible ».
  it "garde l'Intervenant sans approbation et montre l'approbation sur un type dédié" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    with_tenant(demo) do
      expect(VisitorType.find_by!(key: "contractor").requires_approval).to be(false)
      sensitive = VisitorType.find_by!(key: "sensitive_contractor")
      expect([ sensitive.name("fr"), sensitive.name("de"), sensitive.name("en"), sensitive.requires_approval ])
        .to eq([ "Prestataire avec accès sensible", "Dienstleister mit Zugang zu sensiblen Bereichen", "Contractor with sensitive access", true ])
      expect(Visit.where(status: "pending_approval").map { |v| v.visitor_type.key }).to eq([ "sensitive_contractor" ])
    end
  end

  # Comptes de secours de démonstration (SECU-03, SECU-08) : demo.verrou posé par le jeu, demo.secours gardé.
  it "garde les comptes de secours de démonstration" do
    rescue_user = create(:user, :local, login: "demo.secours", password: "mot-de-passe-de-secours-123")
    travel_to(zone.local(2026, 11, 12, 11, 0)) { expect { described_class.new.run }.to output(/Démo : 2 entités/).to_stdout }
    expect(User.where(source: "local").order(:login).pluck(:login)).to eq(%w[demo.secours demo.verrou])
    expect(CrossTenant::Authentication.roles_for(rescue_user, demo).pluck(:key)).to eq([ "admin" ])
  end
end
