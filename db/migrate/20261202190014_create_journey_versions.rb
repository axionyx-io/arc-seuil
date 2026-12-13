# frozen_string_literal: true

# Parcours du kiosque en graphe versionné (V2 point 14, ADR-0032) : par type de visiteur, un brouillon modifiable et des
# versions figées. Une version figée ne change plus et ne s'efface jamais (trigger, comme les signatures) : on sait
# toujours quel parcours un visiteur a suivi (check_ins.journey_version_id). Aucun état « programmé » ni heure de
# publication ici : KioskRelease est le seul planificateur et dit quelle version est servie (contrat G1).
#
# - Un seul brouillon par type, garanti par la base : colonne générée = type tant que la ligne n'est pas figée, NULL
#   ensuite ; index unique (les NULL ne se heurtent pas). Même procédé qu'evacuations.ongoing_site_id.
# - number : 1, 2, 3… attribué au moment de figer, unique par type ; NULL pour le brouillon.
# - visitor_type_id et author_id sans clé étrangère : une version figée survit au type supprimé (un type sans visite
#   se supprime ; son brouillon part avec lui, VisitorType#destroy) et au compte supprimé, comme preuve du parcours.
class CreateJourneyVersions < ActiveRecord::Migration[8.1]
  MESSAGE = "journey_versions: frozen versions are append-only (V2-14)"
  IMMUTABLE = %w[id tenant_id public_id visitor_type_id created_at].freeze

  def up
    create_table :journey_versions do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, limit: 36, null: false, index: { unique: true }
      t.bigint :visitor_type_id, null: false
      t.integer :number
      t.json :document, null: false
      t.string :sha256, limit: 64, null: false
      t.bigint :author_id
      t.datetime :frozen_at
      t.timestamps
    end
    add_column :journey_versions, :draft_visitor_type_id, :virtual, type: :bigint,
               as: "(case when `frozen_at` is null then `visitor_type_id` end)", stored: true
    add_index :journey_versions, :draft_visitor_type_id, unique: true
    add_index :journey_versions, %i[visitor_type_id number], unique: true
    add_index :journey_versions, :author_id

    unchanged = IMMUTABLE.map { |column| "NEW.#{column} <=> OLD.#{column}" }.join(" AND ")
    # Un brouillon se modifie et se fige (frozen_at, number) ; une version figée ne change plus.
    execute <<~SQL
      CREATE TRIGGER journey_versions_no_update BEFORE UPDATE ON journey_versions FOR EACH ROW
      BEGIN
        IF OLD.frozen_at IS NOT NULL OR NOT (#{unchanged}) THEN
          SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '#{MESSAGE}';
        END IF;
      END
    SQL
    # Un brouillon s'abandonne (type supprimé) ; une version figée jamais.
    execute <<~SQL
      CREATE TRIGGER journey_versions_no_delete BEFORE DELETE ON journey_versions FOR EACH ROW
      BEGIN
        IF OLD.frozen_at IS NOT NULL THEN
          SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '#{MESSAGE}';
        END IF;
      END
    SQL
  end

  def down
    execute "DROP TRIGGER IF EXISTS journey_versions_no_update"
    execute "DROP TRIGGER IF EXISTS journey_versions_no_delete"
    drop_table :journey_versions
  end
end
