# frozen_string_literal: true

# Installation neuve SANS seeds (G5 Axionyx du 14/11 12h11, trou trouvé par la revue de VIS-16) :
#   SEUIL_INSTALL_TENANT_NAME="Acme SA" bin/rails "seuil:install[acme,admin.local,Administratrice]"
# crée les rôles intégrés, la première entité et son premier administrateur (compte LOCAL avec TOTP). Règles (revues
# secu_e37ceca et review_e37ceca) :
# - refusée en mode démonstration, et dès qu'une entité existe, sauf FORCE=1 ;
# - un identifiant EXISTANT n'est jamais modifié (ni source, ni ad_guid, ni état, ni mot de passe, ni TOTP) : sans FORCE,
#   refus ; avec FORCE, le rôle administrateur lui est seulement attribué, s'il est ACTIF, dans une entité EXISTANTE
#   (slug inconnu : refus, jamais une seconde entité) ;
# - les secrets (mot de passe, lien TOTP, codes de secours) ne s'affichent que sur un terminal interactif ; sinon il faut
#   SEUIL_INSTALL_SECRETS_FILE, écrit en 0600 (fichier neuf), jamais dans un journal de CI ou de déploiement.
# Les rôles intégrés sont ensuite tenus à jour par seuil:roles:sync, appelé après db:prepare et db:migrate.
module SeuilInstall
  module_function

  def refuse!(message) = abort("seuil:install refusé : #{message}")

  # Où écrire les secrets : terminal interactif, sinon fichier 0600 demandé explicitement ; sinon refus AVANT toute écriture.
  def secrets_target
    # Assistant d'installation (points 21-22) : secrets rendus en JSON sur un descripteur hérité (tube du processus
    # parent), jamais sur disque ni au journal ; l'assistant les affiche une seule fois.
    fd = ENV["SEUIL_INSTALL_SECRETS_FD"].to_s.strip
    if fd.present?
      refuse!("SEUIL_INSTALL_SECRETS_FD invalide") unless fd.match?(/\A\d{1,4}\z/) && fd.to_i >= 3
      return [ :fd, fd.to_i ]
    end
    file = ENV["SEUIL_INSTALL_SECRETS_FILE"].to_s.strip
    # Vérifié AVANT la transaction (secu e37ceca, LOW-3) : sinon le compte serait créé et ses secrets perdus.
    refuse!("#{file} existe déjà : choisissez un fichier neuf") if file.present? && File.exist?(file)
    return [ :file, file ] if file.present?
    return [ :tty, nil ] if $stdout.tty?

    refuse!("la sortie n'est pas un terminal ; les secrets ne s'écrivent jamais dans un journal. Lancez la tâche dans une " \
            "session interactive, ou réglez SEUIL_INSTALL_SECRETS_FILE (fichier neuf, écrit en 0600).")
  end

  def write_secrets(target, lines, data = nil)
    kind, path = target
    return lines.each { |line| puts line } if kind == :tty
    return IO.open(path, "w", autoclose: false) { |io| io.write(JSON.generate(data)); io.flush } if kind == :fd

    File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |f| f.puts(lines) }
    puts "Secrets écrits dans #{path} (0600). Conservez-les hors ligne, puis supprimez le fichier."
  rescue Errno::EEXIST
    refuse!("#{path} existe déjà : choisissez un fichier neuf")
  end
end

namespace :seuil do
  desc "Installation neuve : rôles intégrés, première entité, premier administrateur local (TOTP)"
  task :install, [ :slug, :login, :admin_name ] => :environment do |_t, args|
    SeuilInstall.refuse!("mode démonstration (SEUIL_DEMO_MODE=1)") if Seuil::Demo.enabled?
    # Arguments de la tâche, ou variables (assistant : un nom avec une virgule casserait la syntaxe des arguments rake).
    slug = (args[:slug].presence || ENV["SEUIL_INSTALL_SLUG"]).to_s.strip.downcase
    login = (args[:login].presence || ENV["SEUIL_INSTALL_LOGIN"]).to_s.strip.downcase
    admin_name = (args[:admin_name].presence || ENV["SEUIL_INSTALL_ADMIN_NAME"]).to_s.strip
    tenant_name = ENV["SEUIL_INSTALL_TENANT_NAME"].to_s.strip
    force = ENV["FORCE"] == "1"
    if slug.empty? || login.empty? || (tenant_name.empty? && !force)
      abort "usage : SEUIL_INSTALL_TENANT_NAME=\"Acme SA\" bin/rails \"seuil:install[acme,admin.local,Nom de l'administrateur]\""
    end
    SeuilInstall.refuse!("une entité existe déjà (#{Tenant.count}) ; FORCE=1 pour attribuer le rôle administrateur") if Tenant.exists? && !force

    existing_tenant = Tenant.find_by(slug: slug)
    SeuilInstall.refuse!("entité « #{slug} » inconnue (FORCE n'en crée jamais une seconde)") if force && Tenant.exists? && existing_tenant.nil?
    user = User.find_by(login: login)
    SeuilInstall.refuse!("l'identifiant #{login} existe déjà ; il n'est jamais modifié (FORCE=1 pour lui attribuer le rôle)") if user && !force
    SeuilInstall.refuse!("le compte #{login} est désactivé ; il n'est jamais rouvert par l'installation") if user && !user.active
    target = SeuilInstall.secrets_target unless user # secrets seulement pour un compte créé ici

    secrets = nil
    secret_data = nil
    tenant = nil
    ActiveRecord::Base.transaction do
      RolesSync.run!(actor: "install")
      tenant = existing_tenant || Tenant.create!(slug: slug, name: tenant_name)
      unless user
        password = SecureRandom.alphanumeric(20)
        user = User.create!(login: login, name: admin_name.presence || login, source: "local", active: true, password: password)
        uri, codes = Authentication::Totp.enable!(user)
        secrets = [ "  mot de passe        : #{password}", "  TOTP (otpauth URI)  : #{uri}", "  codes de secours    : #{codes.join(' ')}" ]
        secret_data = { "login" => login, "password" => password, "totp_uri" => uri, "recovery_codes" => codes }
      end
      ActsAsTenant.with_tenant(tenant) do
        admin = Role.built_in.find_by!(key: "admin")
        RoleAssignment.find_or_create_by!(user: user, role: admin) { |assignment| assignment.source = "manual" }
        Seuil::Audit.record("install.completed", actor: "install", subject: tenant,
                                                 after: { "admin" => user.public_id, "existing_account" => secrets.nil? })
      end
    end
    puts "Installation prête : entité « #{tenant.name} » (#{tenant.slug}), administrateur #{login}."
    if secrets
      SeuilInstall.write_secrets(target, [ "Conservez ces informations hors ligne ; elles ne seront plus affichées." ] + secrets, secret_data)
    else
      puts "Compte existant : rôle administrateur attribué, rien d'autre n'a changé (source, état, mot de passe, TOTP)."
    end
  end

  namespace :roles do
    desc "Ajoute aux rôles intégrés les permissions du code qui leur manquent (jamais de retrait, journalisé)"
    task sync: :environment do
      added = RolesSync.run!(actor: "console")
      puts added.empty? ? "Rôles intégrés à jour." : "Permissions ajoutées : #{added.map { |key, perms| "#{key} (#{perms.join(', ')})" }.join('; ')}"
    end
  end
end

# Après chaque db:prepare ET db:migrate (démarrage, bin/setup, déploiement Kamal qui ne lance que db:migrate, bin/restore) :
# rôles intégrés à jour. Jamais en test (la base de test reste vide, spec/support/clean_database.rb).
SEUIL_ROLES_SYNC_AFTER = %w[db:prepare db:migrate].freeze
SEUIL_ROLES_SYNC_AFTER.each do |name|
  next unless Rake::Task.task_defined?(name)

  Rake::Task[name].enhance { Rake::Task["seuil:roles:sync"].invoke unless Rails.env.test? }
end
