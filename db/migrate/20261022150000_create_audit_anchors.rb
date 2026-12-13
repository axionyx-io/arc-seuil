# frozen_string_literal: true

# Ancre du journal d'audit (ADR-0006, recette v2 du 22/10) : nombre d'événements et dernière empreinte de chaque
# chaîne, tenus hors de audit_events. Une table vidée (TRUNCATE/DROP par un compte privilégié) ne correspond plus
# à son ancre : seuil:audit:verify le signale. Reprise des chaînes existantes à la création.
class CreateAuditAnchors < ActiveRecord::Migration[8.1]
  def up
    create_table :audit_anchors do |t|
      t.references :tenant, null: true, foreign_key: true, index: { unique: true }
      t.bigint :events_count, null: false, default: 0
      t.string :last_digest, limit: 64
      t.timestamps
    end
    execute <<~SQL
      INSERT INTO audit_anchors (tenant_id, events_count, last_digest, created_at, updated_at)
      SELECT e.tenant_id, COUNT(*),
             (SELECT e2.digest FROM audit_events e2 WHERE e2.tenant_id <=> e.tenant_id ORDER BY e2.id DESC LIMIT 1),
             NOW(6), NOW(6)
      FROM audit_events e GROUP BY e.tenant_id
    SQL
  end

  def down
    drop_table :audit_anchors
  end
end
