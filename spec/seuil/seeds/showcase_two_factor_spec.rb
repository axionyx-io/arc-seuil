# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : SECU-03, SECU-08 (2FA tous comptes, ajout Axionyx 27/11). Instance de démonstration : avec
# SEUIL_DEMO_TOTP_SECRET (base32), les entités fictives exigent la double authentification et les comptes de démonstration
# de l'annuaire sont enrôlés avec ce secret ; sans la variable, rien n'est activé ni enrôlé ; un enrôlement déjà présent
# n'est jamais réécrit.
RSpec.describe Seuil::Seeds::Showcase do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:secret) { ROTP::Base32.random }
  let(:demo_logins) { YAML.safe_load_file(described_class::DIRECTORY).fetch("users").pluck("login") }

  def seed!(env, install = false) # rubocop:disable Style/OptionalBooleanParameter -- appels seed!("CLÉ" => valeur) : un hash à clés chaînes sans accolades serait pris pour des mots-clés
    stub_const("ENV", ENV.to_h.merge(env))
    travel_to(zone.local(2026, 11, 12, 11, 0)) { expect { described_class.new.run(install: install) }.to output(/Démo :/).to_stdout }
  end

  it "sans SEUIL_DEMO_TOTP_SECRET : ni réglage activé ni compte enrôlé" do
    seed!("SEUIL_DEMO_TOTP_SECRET" => "")
    expect(Tenant.pluck(:two_factor_required)).to all(be(false))
    expect(User.where(login: demo_logins).map(&:otp_enabled?)).to all(be(false))
  end

  it "avec le secret : entités fictives en double authentification, comptes de démonstration enrôlés, rien réécrit ensuite" do
    seed!("SEUIL_DEMO_TOTP_SECRET" => secret)
    expect(Tenant.pluck(:two_factor_required)).to all(be(true))
    users = User.where(login: demo_logins)
    expect(users.size).to eq(demo_logins.size)
    expect(users.map { |u| [ u.otp_enabled?, u.otp_secret ] }.uniq).to eq([ [ true, secret ] ])
    expect(JSON.parse(users.first.otp_backup_codes).size).to eq(Authentication::Totp::BACKUP_CODES)
    expect(Authentication::Totp.verify(users.find_by!(login: "demo.admin"), ROTP::TOTP.new(secret).now)).to be(true)

    # Un compte enrôlé autrement (ou un réglage coupé pendant une démonstration) n'est pas réécrit au passage suivant.
    other = ROTP::Base32.random
    User.find_by!(login: "demo.hote").update!(otp_secret: other)
    Tenant.find_by!(slug: "demo").update!(two_factor_required: false)
    seed!("SEUIL_DEMO_TOTP_SECRET" => ROTP::Base32.random)
    expect(User.find_by!(login: "demo.hote").otp_secret).to eq(other)
    expect(User.find_by!(login: "demo.admin").otp_secret).to eq(secret)
    expect(Tenant.find_by!(slug: "demo").two_factor_required).to be(false)
  end

  it "refuse un secret qui n'est pas du base32" do
    stub_const("ENV", ENV.to_h.merge("SEUIL_DEMO_TOTP_SECRET" => "pas-du-base32!"))
    travel_to(zone.local(2026, 11, 12, 11, 0)) do
      expect { described_class.new.run }.to raise_error(ArgumentError, /SEUIL_DEMO_TOTP_SECRET/)
    end
  end

  # Point 14 du chantier du 27/11 (comptes d'audit enrôlés) : un compte de l'ANNUAIRE hors jeu (auditeur) qui porte un rôle
  # dans une entité fictive est enrôlé au même secret à la remise à neuf suivante (bases neuves : un enrôlement fait à
  # l'écran y serait perdu ; depuis le 28/11, le passage horaire n'enrôle plus personne). Un compte sans rôle dans une entité fictive ne l'est jamais.
  it "enrôle aussi un compte de l'annuaire hors jeu qui a un rôle dans une entité fictive, jamais un compte sans rôle" do
    seed!("SEUIL_DEMO_TOTP_SECRET" => secret)
    auditor = User.create!(login: "audit.exemple", name: "Auditeur Exemple", email: "audit@exemple.example", source: "ldap")
    stranger = User.create!(login: "sans.role", name: "Sans Rôle", email: "sans.role@exemple.example", source: "ldap")
    demo = Tenant.find_by!(slug: "demo")
    with_tenant(demo) { RoleAssignment.create!(user: auditor, role: Role.find_by!(key: "reception"), source: "manual") }
    seed!({ "SEUIL_DEMO_TOTP_SECRET" => secret }, true) # remise à neuf suivante
    expect(auditor.reload).to be_otp_enabled
    expect(ROTP::TOTP.new(secret).verify(ROTP::TOTP.new(auditor.otp_secret).now)).to be_present
    expect(stranger.reload).not_to be_otp_enabled
  end
end
