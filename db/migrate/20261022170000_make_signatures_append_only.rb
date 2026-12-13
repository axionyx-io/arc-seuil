# frozen_string_literal: true

# Valeur probante des signatures (KIO-05, relecture b09) : empreintes figées du texte signé (titre, corps dans la
# langue affichée, validité) et de l'image, langue affichée ; la table devient ajout seul, comme audit_events
# (ADR-0006) : UPDATE et DELETE refusés par des triggers créés sous le compte de migration. Une purge de
# conservation (ADM-12, lot 3) passera par ce compte.
class MakeSignaturesAppendOnly < ActiveRecord::Migration[8.1]
  def up
    add_column :signatures, :policy_sha256, :string, limit: 64, after: :policy_version
    add_column :signatures, :image_sha256, :string, limit: 64, after: :policy_sha256
    add_column :signatures, :locale, :string, limit: 5, after: :image_sha256
    execute <<~SQL
      CREATE TRIGGER signatures_no_update BEFORE UPDATE ON signatures
      FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'signatures is append-only (KIO-05)'
    SQL
    execute <<~SQL
      CREATE TRIGGER signatures_no_delete BEFORE DELETE ON signatures
      FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'signatures is append-only (KIO-05)'
    SQL
  end

  def down
    execute "DROP TRIGGER IF EXISTS signatures_no_update"
    execute "DROP TRIGGER IF EXISTS signatures_no_delete"
    remove_column :signatures, :locale
    remove_column :signatures, :image_sha256
    remove_column :signatures, :policy_sha256
  end
end
