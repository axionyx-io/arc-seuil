# frozen_string_literal: true

# Vérification d'une base restaurée (DISP-05, critère de sortie du lot 3) : `bin/rails seuil:restore:verify`, appelé
# par bin/restore et bin/restore-check. Sans donnée personnelle dans le rapport (comptes seulement) :
# - journal d'audit : chaîne globale et chaîne de chaque entité intactes et conformes à leur ancre ;
#   - triggers d'ajout seul (journal, signatures) exactement ceux du schéma du code (recréés par bin/restore), et
#     aucune routine, aucun événement, aucune vue dans les deux bases ;
# - chiffrement : chaque attribut chiffré d'un échantillon de chaque modèle se déchiffre avec les clés de .env
#   (clés absentes ou différentes → échec, la restauration n'est pas utilisable) ;
# - fichiers : chaque pièce jointe existe dans le stockage et son contenu déchiffré a la somme de contrôle enregistrée.
# Lecture de toutes les entités (comptes seulement), d'où sa place sous CrossTenant (SECU-04, docs/developpement.md, règle 1).
module CrossTenant
  module RestoreVerification
    SAMPLE = 200

    module_function

    def run(sample: SAMPLE)
      report = { audit: audit, triggers: triggers, encryption: ActsAsTenant.without_tenant { encryption(sample) }, files: files,
                 counts: counts }
      report[:ok] = %i[audit triggers encryption files].all? { |part| report[part][:ok] }
      report
    end

    def audit
      chains = ([ nil ] + Tenant.order(:id).to_a).map do |tenant|
        result = Seuil::Audit.verify(tenant)
        { chain: tenant ? tenant.slug : "(global)", ok: result[:ok], events: result[:count], anchored: result[:anchored] }
      end
      { ok: chains.all? { |c| c[:ok] }, chains: chains }
    end

    TRIGGERS_QUERY = "SELECT trigger_name FROM information_schema.triggers WHERE trigger_schema IN (?)"
    EXTRA_OBJECTS_QUERY = <<~SQL.squish
      SELECT CONCAT('routine ', routine_name) FROM information_schema.routines WHERE routine_schema IN (?)
      UNION ALL SELECT CONCAT('event ', event_name) FROM information_schema.events WHERE event_schema IN (?)
      UNION ALL SELECT CONCAT('view ', table_name) FROM information_schema.views WHERE table_schema IN (?)
    SQL

    # Objets de base des deux bases restaurées (principale et files) : exactement les triggers d'ajout seul de
    # db/structure.sql (journal d'audit, signatures), et aucune routine, aucun événement, aucune vue.
    # information_schema ne les montre qu'au compte qui en a le droit : la tâche tourne avec le compte de migration.
    # Corps comparés au texte du code (ADR-0025 B1 : le trigger d'UPDATE des signatures n'autorise que l'effacement de
    # l'empreinte de l'image ; un corps différent, même sous le bon nom, rend la restauration inutilisable).
    def triggers
      definitions = Seuil::StructureTriggers.definitions
      expected = Seuil::StructureTriggers.names
      present = select_values(TRIGGERS_QUERY)
      extra = select_values(EXTRA_OBJECTS_QUERY, times: 3)
      bodies = trigger_bodies
      altered = definitions.reject { |d| Seuil::StructureTriggers.normalize(bodies[d.name]) == Seuil::StructureTriggers.normalize(d.body) }
                           .map(&:name) & present
      { ok: expected.any? && expected.sort == present.sort && definitions.map(&:name).sort == expected.sort && altered.empty? && extra.empty?,
        expected: expected.size, missing: expected - present, unexpected: (present - expected) + extra, altered: altered }
    end

    TRIGGER_BODIES_QUERY = "SELECT trigger_name, action_statement FROM information_schema.triggers WHERE trigger_schema = DATABASE()"

    # { nom => corps } des triggers de la base principale (compte de migration : information_schema les montre).
    def trigger_bodies
      ActiveRecord::Base.connection.select_rows(TRIGGER_BODIES_QUERY).to_h
    end

    def select_values(sql, times: 1)
      connection = ActiveRecord::Base.connection
      schemas = [ connection.current_database, SolidQueue::Record.connection.current_database ]
      connection.select_values(ActiveRecord::Base.sanitize_sql_array([ sql, *Array.new(times) { schemas } ]))
    end

    def encryption(sample)
      Rails.application.eager_load!
      models = ApplicationRecord.descendants.select { |m| !m.abstract_class? && m.encrypted_attributes.present? && m.table_exists? }
      failures = 0
      checked = models.sum do |model|
        model.order(:id).limit(sample).sum do |record|
          model.encrypted_attributes.each { |attribute| record.public_send(attribute) }
          1
        rescue ActiveRecord::Encryption::Errors::Base
          failures += 1
          0
        end
      end
      { ok: failures.zero?, records: checked, failures: failures, models: models.map(&:name).sort }
    end

    def files
      missing = corrupted = 0
      count = 0
      ActiveStorage::Blob.find_each do |blob|
        count += 1
        next missing += 1 unless blob.service.exist?(blob.key)

        corrupted += 1 unless OpenSSL::Digest::MD5.base64digest(blob.download) == blob.checksum
      rescue StandardError
        corrupted += 1
      end
      { ok: missing.zero? && corrupted.zero?, blobs: count, missing: missing, corrupted: corrupted }
    end

    def counts
      ActsAsTenant.without_tenant { raw_counts }
    end

    def raw_counts
      { tenants: Tenant.count, sites: Site.count, users: User.count, visitors: Visitor.count, visits: Visit.count,
        check_ins: CheckIn.count, signatures: Signature.count, audit_events: AuditEvent.count, blobs: ActiveStorage::Blob.count }
    end
  end
end
