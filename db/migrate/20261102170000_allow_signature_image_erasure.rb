# frozen_string_literal: true

# ADR-0025 partie B1 : l'image de la signature manuscrite est effacée avec les autres
# données du visiteur ; la ligne reste comme preuve (date, version, empreinte du texte signé), sans empreinte de
# l'image. Le trigger d'UPDATE n'autorise plus qu'une écriture : `image_sha256` d'une valeur à NULL, toutes les autres
# colonnes inchangées (comparaison NULL-sûre `<=>`). Toute autre modification reste refusée ; le trigger de DELETE est
# inchangé. Une colonne ajoutée à `signatures` doit être ajoutée à COLUMNS (spec/models/signature_trigger_spec.rb).
class AllowSignatureImageErasure < ActiveRecord::Migration[8.1]
  COLUMNS = %w[id tenant_id visitor_id policy_id policy_version policy_sha256 locale signed_at expires_at check_in_id via
               created_at updated_at].freeze
  MESSAGE = "signatures is append-only (KIO-05)"

  def up
    unchanged = COLUMNS.map { |column| "NEW.#{column} <=> OLD.#{column}" }.join(" AND ")
    execute "DROP TRIGGER IF EXISTS signatures_no_update"
    execute <<~SQL
      CREATE TRIGGER signatures_no_update BEFORE UPDATE ON signatures FOR EACH ROW
      BEGIN
        IF NOT (OLD.image_sha256 IS NOT NULL AND NEW.image_sha256 IS NULL AND #{unchanged}) THEN
          SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '#{MESSAGE}';
        END IF;
      END
    SQL
  end

  def down
    execute "DROP TRIGGER IF EXISTS signatures_no_update"
    execute <<~SQL
      CREATE TRIGGER signatures_no_update BEFORE UPDATE ON signatures
      FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '#{MESSAGE}'
    SQL
  end
end
