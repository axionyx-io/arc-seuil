# frozen_string_literal: true

# Sauvegarde et restauration (DISP-05) : tâches appelées par bin/backup, bin/restore et bin/restore-check.
namespace :seuil do
  namespace :backup do
    desc "Journalise une sauvegarde ou une restauration (chaîne globale) : seuil:backup:record[backup.created,fichier,octets,sha256]"
    task :record, %i[action file bytes sha256] => :environment do |_t, args|
      abort "action inconnue : #{args[:action]}" unless %w[backup.created backup.restored].include?(args[:action])
      Seuil::Audit.record(args[:action], actor: "backup", tenant: nil,
                                         after: { "file" => File.basename(args[:file].to_s), "bytes" => args[:bytes].to_i, "sha256" => args[:sha256].to_s })
    end
  end

  namespace :restore do
    desc "Comptes de la base courante en JSON (comparaison avant et après restauration, bin/restore-check)"
    task counts: :environment do
      puts CrossTenant::RestoreVerification.counts.to_json
    end

    desc "Complète la base de démonstration : signature avec image, photo de visiteur, logo (bin/restore-check ; development)"
    task demo_data: :environment do
      abort "seuil:restore:demo_data : development seulement" unless Rails.env.development?
      acme = Tenant.find_by!(slug: "acme")
      width = 300
      height = 120
      rows = Array.new(height) { |y| Array.new(width * 4, 0).tap { |row| row[((y * width / height) * 4) + 3] = 255 } }
      png = SignaturePng.encode(width, height, 6, rows)
      ActsAsTenant.with_tenant(acme) do
        visitor = Visitor.order(:id).first!
        policy = Policy.where(active: true).order(:id).first!
        signature = Signature.new(visitor: visitor, policy: policy, policy_version: policy.version, signed_at: Time.current,
                                  expires_at: 1.year.from_now, via: "link", locale: "fr", policy_sha256: policy.content_sha256("fr"),
                                  image_sha256: Digest::SHA256.hexdigest(png))
        signature.image.attach(io: StringIO.new(png), filename: "signature.png", content_type: "image/png")
        signature.save!
        visitor.photo.attach(io: StringIO.new(png), filename: "photo.png", content_type: "image/png")
        SiteTenant.where(tenant: acme).order(:id).first!.logo.attach(io: StringIO.new(png), filename: "logo.png", content_type: "image/png")
      end
      puts "signature, photo et logo ajoutés à Acme SA"
    end

    desc "Recrée les triggers d'ajout seul depuis db/structure.sql (code de l'installation, jamais l'archive) ; compte admin"
    task triggers: :environment do
      definitions = Seuil::StructureTriggers.definitions
      abort "aucun trigger dans db/structure.sql" if definitions.empty?
      unparsed = Seuil::StructureTriggers.names - definitions.map(&:name)
      abort "triggers de db/structure.sql non reconnus : #{unparsed.join(', ')}" if unparsed.any?
      connection = ActiveRecord::Base.connection
      definitions.each do |definition|
        connection.execute("DROP TRIGGER IF EXISTS `#{definition.name}`")
        connection.execute(definition.create_sql)
      end
      present = connection.select_values("SELECT trigger_name FROM information_schema.triggers WHERE trigger_schema = DATABASE()")
      missing = definitions.map(&:name) - present
      abort "triggers absents après recréation : #{missing.join(', ')}" if missing.any?
      puts "#{definitions.size} triggers recréés : #{definitions.map(&:name).join(', ')}"
    end

    desc "Vérifie une base restaurée : journal d'audit, déchiffrement, fichiers (JSON ; code 1 en cas d'échec)"
    task verify: :environment do
      abort "seuil:restore:verify se lance avec SEUIL_DATABASE_ROLE=admin (triggers visibles)" unless ENV["SEUIL_DATABASE_ROLE"] == "admin"
      report = CrossTenant::RestoreVerification.run
      puts JSON.pretty_generate(report)
      abort "Restauration inutilisable : voir le rapport ci-dessus" unless report[:ok]
    end
  end
end
