# frozen_string_literal: true

# Les triggers append-only de audit_events ont été créés par le compte applicatif quand il détenait tous les
# droits. Depuis la séparation des comptes (ADR-0006, recette v2 du 22/10), le compte applicatif n'a plus le
# privilège TRIGGER : on recrée les triggers sous le compte de migration pour qu'ils restent activables.
class RecreateAuditTriggersUnderMigrationAccount < ActiveRecord::Migration[8.1]
  def up
    execute "DROP TRIGGER IF EXISTS audit_events_no_update"
    execute "DROP TRIGGER IF EXISTS audit_events_no_delete"
    execute <<~SQL
      CREATE TRIGGER audit_events_no_update BEFORE UPDATE ON audit_events
      FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'audit_events is append-only (SECU-06)'
    SQL
    execute <<~SQL
      CREATE TRIGGER audit_events_no_delete BEFORE DELETE ON audit_events
      FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'audit_events is append-only (SECU-06)'
    SQL
  end

  def down
    # Les triggers restent : ils sont indispensables (SECU-06).
  end
end
