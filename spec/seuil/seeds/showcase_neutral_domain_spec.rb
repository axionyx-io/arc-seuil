# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : règle 7 du projet (aucun client nommé, exemples neutres), §11 (instance de présentation).
# Contrôle d'Axionyx du 28/11 19h46 (lot C, c4) : « demo-sa » est un ancien nom ; il restait dans les adresses des comptes
# de l'annuaire de démonstration (lea.fontaine@demo-sa.example…), du compte à verrouiller (secours.demo@demo-sa.example,
# vu dans la boîte de démonstration et dans « Envois » : rôle réception) et donc dans l'annuaire LDAP tiré du jeu. Le jeu de
# démonstration, son annuaire généré et le compte local n'utilisent que le domaine neutre de l'entité présentée
# (« Votre entreprise » → votre-entreprise.example) et celui de l'entité partenaire.
RSpec.describe Seuil::Seeds::Showcase do # domaine neutre, jamais « demo-sa »
  let(:domains) { %w[votre-entreprise.example demo-partenaire.example] }

  it "le fichier de l'annuaire et le jeu ne citent jamais demo-sa" do
    expect(File.read(Seuil::Seeds::Showcase::DIRECTORY)).not_to match(/demo-sa/i)
    expect(File.read(Rails.root.join("db/seeds/showcase.rb"))).not_to match(/demo-sa/i)
  end

  it "chaque compte de l'annuaire de démonstration a une adresse au domaine de son entité" do
    users = YAML.safe_load_file(Seuil::Seeds::Showcase::DIRECTORY).fetch("users")
    expect(users.map { |u| u.fetch("email").split("@").last }.uniq - domains).to eq([])
    expect(users.find { |u| u["login"] == "demo.admin" }["email"]).to eq("lea.fontaine@votre-entreprise.example")
  end

  it "l'annuaire LDAP généré (seuil:showcase_ldif) ne contient aucune adresse demo-sa" do
    ldif = Seuil::Seeds::ShowcaseLdif.call
    expect(ldif).not_to match(/demo-sa/i)
    expect(ldif.scan(/^mail: \S+@(\S+)$/).flatten.uniq - domains).to eq([])
  end
end
