# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : INT-01, ADM-01 (relecture d'Axionyx du 28/11 sur la démo) : à la remise à neuf, le premier
# e-mail aux administrateurs (« connexion unique modifiée ») partait à l'adresse du jeu de démonstration et non à celle de
# l'annuaire relié ; Envois montrait une adresse que l'annuaire avait changée. L'annuaire relié fait foi avant tout envoi.
RSpec.describe Seuil::Seeds::Showcase do
  before do
    stub_const("ENV", ENV.to_h.merge("SEUIL_DEMO_SSO_CLIENT_SECRET" => "secret-de-test",
                                     "SEUIL_DEMO_SSO_ISSUER" => "https://idp.example/realms/seuil-demo",
                                     "SEUIL_DEMO_SSO_DOMAIN" => "votre-entreprise.example"))
  end

  it "synchronise l'annuaire relié avant d'envoyer quoi que ce soit, puis écrit à l'adresse de l'annuaire" do
    data = YAML.safe_load_file(described_class::DIRECTORY)
    data["users"].each { |u| u["email"] = u["email"].sub("@", ".annuaire@") }
    file = Tempfile.new([ "annuaire", ".yml" ]).tap { |f| f.write(data.to_yaml) && f.flush }
    seed = described_class.new
    allow(seed).to receive(:directory_for_sync).and_return(Seuil::Adapters::Directory::Fake.new(path: file.path))
    expect { seed.run }.to output.to_stdout
    admin = User.find_by!(login: "demo.admin")
    expect(admin.email).to include(".annuaire@")
    # Aucun envoi du jeu vers une adresse que l'annuaire a changée (sur la démo : « connexion unique modifiée »).
    stale = data["users"].map { |u| u["email"].sub(".annuaire@", "@") }
    recipients = ActsAsTenant.without_tenant { Notification.all.map(&:recipient) }
    expect(recipients & stale).to be_empty
  ensure
    file&.close!
  end

  # Condition d'Axionyx (28/11 04h37) : annuaire injoignable pendant la remise à neuf = journalisé, et le jeu continue ;
  # jamais une démo vide.
  [ Seuil::Adapters::Directory::Base::Unavailable.new("LDAP injoignable"), RuntimeError.new("panne imprévue") ].each do |error|
    it "continue sans l'annuaire (#{error.class.name.demodulize}) : journalisé, comptes et journée du jeu présents" do
      down = Seuil::Adapters::Directory::Fake.new(path: described_class::DIRECTORY)
      allow(down).to receive(:each_user).and_raise(error)
      seed = described_class.new
      allow(seed).to receive(:directory_for_sync).and_return(down)
      expect { seed.run }.to output(/Démo : 2 entités, 3 sites, 3 kiosques/).to_stdout
      expect(User.find_by!(login: "demo.admin")).to be_active
      expect(ActsAsTenant.without_tenant { Visit.count }).to be > 0
      expect(ActsAsTenant.without_tenant { AuditEvent.where(action: "directory.sync_aborted").count }).to eq(1)
    end
  end
end
