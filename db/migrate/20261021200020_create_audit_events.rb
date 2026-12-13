# frozen_string_literal: true

# Journal d'audit en ajout seul (SECU-06, ADR-0006) : toute mise à jour ou suppression est refusée
# par MySQL lui-même (triggers), le modèle est en lecture seule après création, et chaque ligne
# chaîne l'empreinte de la précédente (prev_digest → digest) pour rendre toute altération détectable.
class CreateAuditEvents < ActiveRecord::Migration[8.1]
  def up
    create_table :audit_events do |t|
      t.references :tenant, foreign_key: true
      t.string :actor_type, limit: 32
      t.bigint :actor_id
      t.string :actor_label
      t.string :action, limit: 64, null: false
      t.string :subject_type, limit: 64
      t.bigint :subject_id
      t.text :before
      t.text :after
      t.string :ip, limit: 45
      t.string :user_agent
      t.string :request_id, limit: 64
      t.datetime :occurred_at, precision: 6, null: false
      t.string :prev_digest, limit: 64
      t.string :digest, limit: 64, null: false
      t.datetime :created_at, precision: 6, null: false
    end
    add_index :audit_events, [ :tenant_id, :occurred_at ]
    add_index :audit_events, [ :tenant_id, :action ]
    add_index :audit_events, [ :subject_type, :subject_id ]
    add_index :audit_events, [ :actor_type, :actor_id ]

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
    execute "DROP TRIGGER IF EXISTS audit_events_no_update"
    execute "DROP TRIGGER IF EXISTS audit_events_no_delete"
    drop_table :audit_events
  end
end
