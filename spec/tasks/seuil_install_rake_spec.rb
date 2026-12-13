# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : ADM-09 (rôles), SECU-06 (journalisé), VIS-16 (une permission ajoutée au code atteint les rôles
# intégrés d'une installation existante). Trou d'installation (revue VIS-16, cdc_baf3297_vis16 MEDIUM ; G5 Axionyx du
# 14/11 12h11) : installation neuve SANS seeds, et rôles intégrés tenus à jour hors seeds (seuil:roles:sync).
RSpec.describe "Tâches seuil:install et seuil:roles:sync", type: :request do
  before { Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:install") }
  after { FileUtils.rm_f(Dir[Rails.root.join("tmp/install-secrets-*.txt")]) } # secrets d'essai jamais laissés sur disque

  def run(task, *args, env: {})
    Rake::Task[task].reenable
    output = StringIO.new
    $stdout = output
    saved = env.keys.to_h { |k| [ k, ENV.fetch(k, nil) ] }
    env.each { |k, v| ENV[k] = v }
    Rake::Task[task].invoke(*args)
    output.string
  ensure
    saved&.each { |k, v| ENV[k] = v }
    $stdout = STDOUT
  end

  def admin_role = Role.built_in.find_by!(key: "admin")

  it "resynchronise une ligne admin ancienne : ajoute ce qui manque, ne retire rien, ne touche pas un rôle d'entité ; idempotent" do
    Seuil::Permissions.install_built_in_roles!
    full = Seuil::Permissions::BUILT_IN_ROLES.fetch("admin")
    old = full - [ full.last ] + [ "permission.historique" ] # ligne d'une version antérieure : une permission en moins, une en trop
    admin_role.update_column(:permissions, old) # rubocop:disable Rails/SkipsModelValidations -- ligne d'une version antérieure, telle quelle
    tenant = create(:tenant, :acme)
    custom = ActsAsTenant.with_tenant(tenant) { create(:role, tenant: tenant, key: "accueil_reduit", permissions: [ Seuil::Permissions::VISITS_READ_OWN ]) }
    output = run("seuil:roles:sync")
    expect(output).to include("admin (#{full.last})")
    expect(admin_role.reload.permissions).to match_array(full + [ "permission.historique" ]) # jamais de retrait
    expect(custom.reload.permissions).to eq([ Seuil::Permissions::VISITS_READ_OWN ])
    expect(ActsAsTenant.without_tenant { AuditEvent.where(action: "roles.synced").count }).to eq(1) # chaîne globale
    expect(run("seuil:roles:sync")).to include("à jour")
    expect(ActsAsTenant.without_tenant { AuditEvent.where(action: "roles.synced").count }).to eq(1) # chaîne globale
  end

  def secrets_file = Rails.root.join("tmp/install-secrets-#{SecureRandom.hex(4)}.txt").to_s

  def install!(slug = "acme", login = "admin.local", env: {})
    run("seuil:install", slug, login, "Administratrice", env: { "SEUIL_INSTALL_TENANT_NAME" => "Acme SA", "SEUIL_INSTALL_SECRETS_FILE" => secrets_file }.merge(env))
  end

  it "installe sur une base vide (sans seeds) : rôles, première entité, administrateur local TOTP ; secrets dans un fichier 0600 seulement" do
    expect([ Tenant.count, Role.count, User.count ]).to eq([ 0, 0, 0 ])
    file = secrets_file
    output = install!(env: { "SEUIL_INSTALL_SECRETS_FILE" => file })
    expect(output).not_to include("otpauth://")
    expect(File.stat(file).mode & 0o777).to eq(0o600)
    expect(File.read(file)).to include("mot de passe", "otpauth://", "codes de secours")
    tenant = Tenant.find_by!(slug: "acme")
    user = User.find_by!(login: "admin.local")
    expect([ user.source, user.otp_secret.present?, Role.built_in.count ]).to eq([ "local", true, Seuil::Permissions::BUILT_IN_ROLES.size ])
    context = AuthContext.new(user, tenant)
    expect(Seuil::Permissions::BUILT_IN_ROLES.fetch("admin").reject { |permission| context.can?(permission) }).to eq([])
    expect(ActsAsTenant.with_tenant(tenant) { AuditEvent.where(action: "install.completed").count }).to eq(1)
  ensure
    FileUtils.rm_f(file)
  end

  # Assistant d'installation (points 21-22) : arguments par variables (un nom avec virgule casserait la syntaxe rake) et
  # secrets en JSON sur un descripteur hérité, jamais sur disque ni sur la sortie.
  it "assistant : arguments par variables, secrets en JSON sur le descripteur, rien sur la sortie ni sur disque" do
    reader, writer = IO.pipe
    before = Dir[Rails.root.join("tmp/**/*")].size
    output = run("seuil:install", env: { "SEUIL_INSTALL_TENANT_NAME" => "Acme SA", "SEUIL_INSTALL_SLUG" => "acme",
                                         "SEUIL_INSTALL_LOGIN" => "Admin.Local", "SEUIL_INSTALL_ADMIN_NAME" => "Dupont, Claire",
                                         "SEUIL_INSTALL_SECRETS_FD" => writer.fileno.to_s })
    writer.close
    data = JSON.parse(reader.read)
    user = User.find_by!(login: "admin.local")
    expect(user.name).to eq("Dupont, Claire")
    expect(data.keys).to match_array(%w[login password totp_uri recovery_codes])
    expect([ data["login"], data["totp_uri"], data["recovery_codes"].size ]).to match([ "admin.local", start_with("otpauth://"), be >= 8 ])
    expect(user.authenticate(data["password"])).to be_truthy
    expect(output).not_to include(data["password"], "otpauth://")
    expect(Dir[Rails.root.join("tmp/**/*")].size).to eq(before)
  ensure
    reader&.close
    writer&.close unless writer.nil? || writer.closed?
  end

  it "assistant : descripteur invalide refusé avant toute écriture" do
    expect { run("seuil:install", "acme", "admin.local", "A", env: { "SEUIL_INSTALL_TENANT_NAME" => "Acme SA", "SEUIL_INSTALL_SECRETS_FD" => "1" }) }
      .to raise_error(SystemExit)
    expect(User.count).to eq(0)
  end

  it "refuse un fichier de secrets qui existe déjà, avant toute écriture (jamais un compte créé aux secrets perdus)" do
    file = secrets_file
    File.write(file, "déjà là")
    expect { install!(env: { "SEUIL_INSTALL_SECRETS_FILE" => file }) }.to raise_error(SystemExit)
    expect([ Tenant.count, User.count, File.read(file) ]).to eq([ 0, 0, "déjà là" ])
  end

  it "refuse d'écrire les secrets hors d'un terminal sans fichier demandé, avant toute écriture" do
    expect { install!(env: { "SEUIL_INSTALL_SECRETS_FILE" => "" }) }.to raise_error(SystemExit)
    expect([ Tenant.count, User.count ]).to eq([ 0, 0 ])
  end

  it "avec FORCE, n'attribue que le rôle à un compte existant actif d'une entité existante, sans rien modifier d'autre" do
    install!
    ldap = User.create!(login: "c.annuaire", name: "Claire Annuaire", source: "ldap", ad_guid: SecureRandom.uuid, active: true)
    before = ldap.reload.attributes.slice("source", "ad_guid", "active", "password_digest", "otp_secret")
    output = run("seuil:install", "acme", "c.annuaire", "x", env: { "FORCE" => "1" })
    expect(output).to include("rien d'autre n'a changé")
    expect(ldap.reload.attributes.slice("source", "ad_guid", "active", "password_digest", "otp_secret")).to eq(before)
    expect(AuthContext.new(ldap, Tenant.find_by!(slug: "acme")).can?(Seuil::Permissions::ROLES_MANAGE)).to be(true)
  end

  it "refuse un compte désactivé (jamais rouvert) et un slug inconnu avec FORCE" do
    install!
    gone = User.create!(login: "e.parti", name: "Parti", source: "ldap", ad_guid: SecureRandom.uuid, active: false)
    expect { run("seuil:install", "acme", "e.parti", "x", env: { "FORCE" => "1" }) }.to raise_error(SystemExit)
    expect(gone.reload.active).to be(false)
    expect { run("seuil:install", "acmee", "nouvel.admin", "x", env: { "FORCE" => "1", "SEUIL_INSTALL_SECRETS_FILE" => secrets_file }) }
      .to raise_error(SystemExit)
    expect(Tenant.pluck(:slug)).to eq([ "acme" ]) # jamais une seconde entité par une faute de frappe
  end

  it "refuse, sur une base sans entité, un identifiant qui existe déjà (jamais converti en compte local)" do
    ldap = User.create!(login: "c.annuaire", name: "Claire Annuaire", source: "ldap", ad_guid: SecureRandom.uuid, active: true)
    expect { install!("acme", "c.annuaire") }.to raise_error(SystemExit)
    expect([ Tenant.count, ldap.reload.source ]).to eq([ 0, "ldap" ])
  end

  it "refuse une seconde installation sans FORCE, et en mode démonstration" do
    install!
    expect { install!("globex", "autre.admin", env: { "SEUIL_INSTALL_TENANT_NAME" => "Globex SA" }) }.to raise_error(SystemExit)
    expect(Tenant.pluck(:slug)).to eq([ "acme" ])
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    expect { install!(env: { "FORCE" => "1" }) }.to raise_error(SystemExit)
  end

  # Revue e37ceca (MEDIUM) : db:prepare sur une base neuve exécute db/seeds.rb.
  it "n'installe aucune donnée de démonstration en production sans SEUIL_DEMO_MODE ni SEUIL_SHOWCASE (ancre globale seulement)" do
    allow(Rails.env).to receive_messages(production?: true, test?: false)
    allow(AuditAnchor).to receive(:ensure_global!) # connexion à part, hors de la transaction de test
    saved = %w[SEUIL_DEMO_MODE SEUIL_SHOWCASE].to_h { |k| [ k, ENV.delete(k) ] }
    expect { load Rails.root.join("db/seeds.rb") }.to output(/ignorées en production/).to_stdout
    expect([ Tenant.count, User.count ]).to eq([ 0, 0 ])
    expect(AuditAnchor).to have_received(:ensure_global!) # l'ancre de la chaîne globale, elle, est bien posée
  ensure
    saved&.each { |k, v| ENV[k] = v if v }
  end

  # Revue e37ceca (MEDIUM) : Kamal et bin/restore ne lancent que db:migrate.
  it "enchaîne seuil:roles:sync après db:prepare ET db:migrate" do
    %w[db:prepare db:migrate].each do |name|
      origins = Rake::Task[name].actions.map { |action| action.source_location&.first.to_s }
      expect(origins).to include(end_with("lib/tasks/seuil_install.rake")), name
    end
  end
end
