# frozen_string_literal: true

# Point 18 (V2, ADR-0031) : « enregistrer n'est pas publier ». Une publication de la tablette est un INSTANTANÉ immuable
# par entité et par site : ce que la tablette affiche (apparence, parcours, textes, chacun une « part ») figé au clic sur
# « Publier », servi à partir de `publish_at` (maintenant, dans N minutes, à une heure du site). Le brouillon vit dans
# les tables de chaque lot ; la tablette et la validation serveur ne lisent que la version effective.
#
# Garanties portées par la BASE (compte de migration, ADR-0006) :
# - au plus UNE version programmée par entité et par site (colonne générée + index unique) : deux « Publier » simultanés
#   ne font jamais deux planifications ;
# - l'instantané, son empreinte, sa portée et son numéro ne changent jamais (trigger) ; l'heure de publication ne change
#   que tant que la version est programmée (« Modifier » l'heure) ; seuls l'état et ses horodatages évoluent.
# Tablettes (table `kiosks`, sans tenant_id) : version affichée et état « parcours en cours » remontés par le battement,
# sans aucune donnée de visiteur, pour l'état par tablette de l'administration ; échec de chargement d'une version (M16).
class CreateKioskReleases < ActiveRecord::Migration[8.1]
  IMMUTABLE = %w[id tenant_id site_id public_id number snapshot snapshot_sha256 author_id created_at].freeze
  MESSAGE = "kiosk_releases snapshot is immutable (V2-18)"

  def up
    create_table :kiosk_releases do |t|
      t.references :tenant, null: false, foreign_key: true
      t.string :public_id, null: false, limit: 36
      t.references :site, null: false, foreign_key: true
      t.integer :number, null: false
      t.string :state, null: false, limit: 16
      t.json :snapshot, null: false
      t.string :snapshot_sha256, null: false, limit: 64
      t.datetime :publish_at, null: false
      t.datetime :published_at
      t.datetime :superseded_at
      t.datetime :cancelled_at
      t.references :author, foreign_key: { to_table: :users }
      t.references :cancelled_by, foreign_key: { to_table: :users }
      t.timestamps
    end
    add_index :kiosk_releases, :public_id, unique: true
    add_index :kiosk_releases, %i[tenant_id site_id number], unique: true
    add_index :kiosk_releases, %i[tenant_id site_id state publish_at], name: "index_kiosk_releases_effective"
    add_column :kiosk_releases, :scheduled_site_id, :virtual, type: :bigint,
                                                              as: "(case when (`state` = 'scheduled') then `site_id` end)", stored: true
    add_index :kiosk_releases, %i[tenant_id scheduled_site_id], unique: true, name: "index_kiosk_releases_one_scheduled"
    add_check_constraint :kiosk_releases, "state in ('scheduled','published','superseded','cancelled')", name: "kiosk_releases_state"

    unchanged = IMMUTABLE.map { |column| "NEW.#{column} <=> OLD.#{column}" }.join(" AND ")
    execute <<~SQL
      CREATE TRIGGER kiosk_releases_immutable BEFORE UPDATE ON kiosk_releases FOR EACH ROW
      BEGIN
        IF NOT (#{unchanged}) OR (NOT (NEW.publish_at <=> OLD.publish_at) AND OLD.state <> 'scheduled') THEN
          SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '#{MESSAGE}';
        END IF;
      END
    SQL

    change_table :kiosks, bulk: true do |t|
      t.string :applied_config_version, limit: 16
      t.datetime :applied_at
      t.datetime :busy_since
      t.string :failed_config_version, limit: 16
      t.datetime :failed_at
    end
  end

  def down
    change_table :kiosks, bulk: true do |t|
      t.remove :applied_config_version, :applied_at, :busy_since, :failed_config_version, :failed_at
    end
    execute "DROP TRIGGER IF EXISTS kiosk_releases_immutable"
    drop_table :kiosk_releases
  end
end
