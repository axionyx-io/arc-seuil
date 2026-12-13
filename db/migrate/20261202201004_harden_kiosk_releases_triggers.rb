# frozen_string_literal: true

# Contrôle de code m5 (ADR-0031 « une version publiée est immuable ») : la base interdit aussi la SUPPRESSION d'une
# version et tout retour en arrière d'état. Transitions admises : scheduled → published | cancelled, published →
# superseded ; rien d'autre (cancelled → published, superseded → published… refusés).
class HardenKioskReleasesTriggers < ActiveRecord::Migration[8.1]
  IMMUTABLE = %w[id tenant_id site_id public_id number snapshot snapshot_sha256 author_id created_at].freeze
  MESSAGE = "kiosk_releases snapshot is immutable (V2-18)"
  TRANSITIONS = "NEW.state = OLD.state OR (OLD.state = 'scheduled' AND NEW.state IN ('published','cancelled')) " \
                "OR (OLD.state = 'published' AND NEW.state = 'superseded')"

  def up
    unchanged = IMMUTABLE.map { |column| "NEW.#{column} <=> OLD.#{column}" }.join(" AND ")
    execute "DROP TRIGGER IF EXISTS kiosk_releases_immutable"
    execute <<~SQL
      CREATE TRIGGER kiosk_releases_immutable BEFORE UPDATE ON kiosk_releases FOR EACH ROW
      BEGIN
        IF NOT (#{unchanged}) OR (NOT (NEW.publish_at <=> OLD.publish_at) AND OLD.state <> 'scheduled')
           OR NOT (#{TRANSITIONS}) THEN
          SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '#{MESSAGE}';
        END IF;
      END
    SQL
    execute <<~SQL
      CREATE TRIGGER kiosk_releases_no_delete BEFORE DELETE ON kiosk_releases FOR EACH ROW
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '#{MESSAGE}'
    SQL
  end

  def down
    unchanged = IMMUTABLE.map { |column| "NEW.#{column} <=> OLD.#{column}" }.join(" AND ")
    execute "DROP TRIGGER IF EXISTS kiosk_releases_no_delete"
    execute "DROP TRIGGER IF EXISTS kiosk_releases_immutable"
    execute <<~SQL
      CREATE TRIGGER kiosk_releases_immutable BEFORE UPDATE ON kiosk_releases FOR EACH ROW
      BEGIN
        IF NOT (#{unchanged}) OR (NOT (NEW.publish_at <=> OLD.publish_at) AND OLD.state <> 'scheduled') THEN
          SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '#{MESSAGE}';
        END IF;
      END
    SQL
  end
end
