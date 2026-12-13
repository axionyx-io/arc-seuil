# frozen_string_literal: true

# G5 SECU-06 : chaque chaîne d'audit a sa ligne d'ancre avant toute écriture concurrente (le verrou de chaîne est cette
# ligne, en FOR UPDATE) : entités existantes et chaîne globale (tenant_id NULL, unique par construction ici).
class BackfillAuditAnchors < ActiveRecord::Migration[8.1]
  def up
    execute(<<~SQL)
      INSERT INTO audit_anchors (tenant_id, events_count, last_digest, created_at, updated_at)
      SELECT t.id, 0, NULL, NOW(6), NOW(6) FROM tenants t
      WHERE NOT EXISTS (SELECT 1 FROM audit_anchors a WHERE a.tenant_id = t.id)
    SQL
    return if select_value("SELECT COUNT(*) FROM audit_anchors WHERE tenant_id IS NULL").to_i.positive?

    execute("INSERT INTO audit_anchors (tenant_id, events_count, last_digest, created_at, updated_at) VALUES (NULL, 0, NULL, NOW(6), NOW(6))")
  end

  def down; end
end
