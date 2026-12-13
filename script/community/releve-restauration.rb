# frozen_string_literal: true

# Relevé de l'aller-retour sauvegarde → restauration (lot du 11/12, item 8 ; exigences d'Axionyx 06:32 et
# d'Axionyx 07h33), lancé DANS le conteneur web par script/community/essai et script/community/essai-base-externe :
#   docker compose … exec -T web bin/rails runner /dev/stdin seed    < script/community/releve-restauration.rb
#   docker compose … exec -T web bin/rails runner /dev/stdin releve  < script/community/releve-restauration.rb
#   docker compose … exec -T web bin/rails runner /dev/stdin triggers < script/community/releve-restauration.rb
#   docker compose … run --rm --no-deps -T -e SEUIL_DATABASE_ROLE=admin … migrate bin/rails runner /dev/stdin liste_triggers
# seed : sème, sous l'entité « acme » de l'essai, 3 visiteurs, 3 visites, leurs passages (check_ins) et 3 signatures
#   avec image (pièce du storage), plus des événements du journal d'audit par Seuil::Audit.record.
# releve [id] : une ligne « clé valeur » par mesure. Lignes STABLES, comparées telles quelles avant/après (diff) : nombre
#   de lignes et empreinte du CONTENU brut (colonnes chiffrées comprises) de chaque table, audit_events jusqu'à l'id du
#   relevé avant, ancres des entités, chaîne de chaque entité vérifiée (Seuil::Audit.verify), triggers
#   (information_schema), pièces du storage RELUES (octets téléchargés, somme du blob, intact? des signatures).
#   Lignes « delta » : événements après cet id, chaîne et ancre globales (journal de la sauvegarde et de la restauration).
# triggers : par le compte de l'application, dans une transaction annulée : témoin INSERT et SELECT acceptés, UPDATE et
#   DELETE sur audit_events REFUSÉS par trigger.
# Aucune donnée personnelle réelle : noms et sociétés fictifs (Acme SA, CDC §10.3). N'affiche aucun secret.
require "digest"

mode = ARGV.first
conn = ActiveRecord::Base.connection
tenant = Tenant.find_by!(slug: "acme")

case mode
when "seed"
  png = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")
  ActsAsTenant.with_tenant(tenant) do
    host = User.find_by!(login: "admin.local")
    site = SiteTenant.find_by(tenant: tenant)&.site ||
           Site.create!(name: "Siège Acme (essai)", address: "Rue de l'Essai 1, 1000 Lausanne", time_zone: "Europe/Zurich").tap do |s|
             s.site_tenants.create!(tenant: tenant, primary: true)
           end
    type = VisitorType.find_by(key: "visitor") || VisitorType.first || VisitorType.create!(key: "visitor", name_i18n: { "fr" => "Visiteur" })
    policy = Policy.current_for("safety") ||
             Policy.create!(kind: "safety", version: Policy.next_version("safety"), active: true, validity_days: 365,
                            title_i18n: { "fr" => "Consignes (essai)" }, body_i18n: { "fr" => "<p>Consignes de l'essai.</p>" })
    [ %w[Ada Essai Globex], %w[Bruno Témoin Initech], %w[Chloé Relevé Umbrella] ].each_with_index do |(first, last, company), i|
      at = (i + 1).days.ago.change(hour: 9)
      visitor = Visitor.create!(first_name: first, last_name: last, company: "#{company} SA", email: "#{I18n.transliterate(first).downcase}.essai@exemple.example")
      visit = Visit.create!(site: site, host_user: host, created_by: host, visitor_type: type, scheduled_at: at, duration_min: 60, status: "left")
      VisitVisitor.create!(visit: visit, visitor: visitor, status: "left")
      check_in = CheckIn.create!(visit: visit, visitor: visitor, site: site, arrived_at: at, left_at: at + 1.hour, origin: "desk")
      Signature.create!(visitor: visitor, policy: policy, check_in: check_in, policy_version: policy.version, via: "desk", locale: "fr",
                        signed_at: at, expires_at: at + 365.days, policy_sha256: policy.content_sha256("fr"),
                        image_sha256: Digest::SHA256.hexdigest(png),
                        image: { io: StringIO.new(png), filename: "signature.png", content_type: "image/png" })
      Seuil::Audit.record("visit.created", subject: visit, actor: host)
    end
  end
  # Dind final du 11/12 (34af1b9d) : VisitorSearchTokensJob (toutes les 5 min) pose tenants.visitor_search_tokens_ready_at
  # sur une entité neuve à son PREMIER passage ; tombé entre le relevé avant et le dump (2.20.3 : « table tenants »
  # différente) ou entre les deux relevés d'après (2.33.1 : « le contrôle des triggers a laissé une trace »). Joué ici,
  # avant tout relevé : la marque est posée, le job ne trouve plus aucune entité à traiter (une requête, aucune écriture).
  VisitorSearchTokensJob.perform_now
  abort "jetons de recherche : entité non marquée" if Tenant.where(visitor_search_tokens_ready_at: nil).exists?
  puts "SEMIS_OK"
when "releve"
  # ARGV[1] : dernier id du journal au relevé « avant » (absent : le dernier id courant). bin/community-backup journalise
  # backup.created APRÈS le dump (absent de l'archive) et bin/community-restore backup.restored APRÈS l'import, dans la
  # chaîne GLOBALE (lib/tasks/seuil_backup.rake ; revue de code 06:39, Axionyx 07h40) : audit_events est comparé jusqu'à cet id
  # (lignes STABLES, diff exigé vide) ; ce qui suit et la chaîne et l'ancre globales vont aux lignes « delta », contrôlées
  # à part par l'essai (avant : 0 ligne ; après : exactement backup.restored, chaîne globale et ancre à +1, vérifiées).
  upto = (ARGV[1] || conn.select_value("SELECT COALESCE(MAX(id), 0) FROM audit_events")).to_i
  digest_rows = ->(sql) { rows = conn.select_rows(sql); [ rows.size, Digest::SHA256.hexdigest(Marshal.dump(rows.map { |r| r.map(&:to_s) })) ] }
  %w[tenants users roles role_assignments visitors visits visit_visitors check_ins signatures policies
     active_storage_blobs active_storage_attachments].each do |table|
    n, sha = digest_rows.("SELECT * FROM `#{table}` ORDER BY id")
    puts "table #{table} lignes=#{n} contenu=#{sha}"
  end
  n, sha = digest_rows.("SELECT * FROM audit_events WHERE id <= #{upto} ORDER BY id")
  puts "table audit_events jusqua_id=#{upto} lignes=#{n} contenu=#{sha}"
  puts "audit empreinte_id_#{upto}=#{conn.select_value("SELECT digest FROM audit_events WHERE id = #{upto}")}"
  n, sha = digest_rows.("SELECT * FROM audit_anchors WHERE tenant_id IS NOT NULL ORDER BY id")
  puts "table audit_anchors_entites lignes=#{n} contenu=#{sha}"
  Tenant.order(:id).each do |t|
    v = Seuil::Audit.verify(t)
    puts "audit chaine #{t.slug} ok=#{v[:ok]} evenements=#{v[:count]} ancre=#{v[:anchored]} tronquee=#{v[:truncated]}"
  end
  # Marque des jetons de recherche (VisitorSearchTokensJob, dind final 34af1b9d) : posée au semis, stable ensuite.
  Tenant.order(:id).each { |t| puts "recherche #{t.slug} marque=#{t.visitor_search_tokens_ready_at.present?} dernier_id=#{t.visitor_search_tokens_last_id}" }
  read = ActiveStorage::Blob.order(:id).map { |b| Digest::MD5.base64digest(b.download) == b.checksum }
  puts "storage pieces_relues=#{read.size} conformes=#{read.count(true)}"
  intact = Tenant.order(:id).flat_map { |t| ActsAsTenant.with_tenant(t) { Signature.order(:id).map(&:intact?) } }
  puts "signatures relues=#{intact.size} intactes=#{intact.count(true)}"
  after = conn.select_rows("SELECT action, tenant_id FROM audit_events WHERE id > #{upto} ORDER BY id")
  puts "delta audit lignes_apres=#{after.size} actions=#{after.map { |a, t| "#{a}#{'@entite' if t}" }.join(',')}"
  g = Seuil::Audit.verify(nil)
  puts "delta audit chaine_globale ok=#{g[:ok]} evenements=#{g[:count]} ancre=#{g[:anchored]} tronquee=#{g[:truncated]}"
  puts "delta audit derniere_empreinte=#{conn.select_value('SELECT digest FROM audit_events ORDER BY id DESC LIMIT 1')}"
when "liste_triggers"
  # information_schema.triggers n'affiche une ligne qu'à un compte qui a le droit TRIGGER sur la table : le compte de
  # l'application (DML seul) y lit 0 ligne (mesuré au rejeu à sec du 11/12). Lancé par le compte de MIGRATION
  # (SEUIL_DATABASE_ROLE=admin, conteneur migrate), comme bin/community-restore.
  puts "compte_liste #{conn.select_value('SELECT CURRENT_USER()').sub(/@.*/, '@…')}"
  conn.select_rows("SELECT trigger_name, event_manipulation, event_object_table, action_statement FROM information_schema.triggers " \
                   "WHERE trigger_schema = DATABASE() ORDER BY trigger_name").each do |name, event, table, body|
    puts "trigger #{name} #{event} #{table} #{Digest::SHA256.hexdigest(body.to_s)[0, 16]}"
  end
when "triggers"
  puts "compte #{conn.select_value('SELECT CURRENT_USER()').sub(/@.*/, '@…')}"
  ActiveRecord::Base.transaction do
    puts "temoin SELECT accepte lignes=#{conn.select_value('SELECT COUNT(*) FROM audit_events')}"
    conn.execute("INSERT INTO audit_events (action, occurred_at, digest, created_at) VALUES ('essai.temoin', NOW(6), REPEAT('0', 64), NOW(6))")
    puts "temoin INSERT accepte lignes=#{conn.select_value('SELECT COUNT(*) FROM audit_events')}"
    # Ligne visée : le premier événement réel (scellé avant la sauvegarde) ; jamais un id absent (UPDATE de 0 ligne
    # « accepté » sans que le trigger ait été appelé).
    target = conn.select_value("SELECT MIN(id) FROM audit_events WHERE action <> 'essai.temoin'") ||
             conn.select_value("SELECT MAX(id) FROM audit_events")
    puts "ligne visee id=#{target} (#{conn.select_value("SELECT action FROM audit_events WHERE id = #{target.to_i}")})"
    { "UPDATE" => "UPDATE audit_events SET action = 'essai.modifie' WHERE id = #{target.to_i}",
      "DELETE" => "DELETE FROM audit_events WHERE id = #{target.to_i}" }.each do |verb, sql|
      conn.execute(sql)
      puts "#{verb} ACCEPTE (trigger absent)"
    rescue ActiveRecord::StatementInvalid => e
      puts "#{verb} refuse #{e.message[/append-only[^']*/] || e.class.name}"
    end
    raise ActiveRecord::Rollback
  end
  puts "apres annulation lignes=#{conn.select_value('SELECT COUNT(*) FROM audit_events')}"
else
  abort "mode inconnu : seed, releve, liste_triggers ou triggers"
end
