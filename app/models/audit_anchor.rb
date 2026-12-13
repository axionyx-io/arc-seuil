# frozen_string_literal: true

# Ancre d'une chaîne du journal d'audit (ADR-0006) : une ligne par entité (tenant_id NULL = chaîne globale),
# mise à jour dans la transaction de chaque événement par Seuil::Audit. Table technique hors portée d'entité
# (lue par la vérification toutes chaînes confondues) ; écrite uniquement par Seuil::Audit.
class AuditAnchor < ApplicationRecord
  belongs_to :tenant, optional: true

  validates :events_count, numericality: { greater_than_or_equal_to: 0 }

  def self.for_chain(tenant)
    tenant ? find_by(tenant_id: tenant.id) : where(tenant_id: nil).order(:id).first
  end

  # Verrou de la chaîne (Seuil::Audit) : la ligne d'ancre en FOR UPDATE. Elle existe dès la création de l'entité
  # (Tenant after_create, migration pour les entités existantes et la chaîne globale) : aucun verrou d'intervalle sur
  # une ligne absente, partagé entre entités. Ancre manquante (base ancienne) : créée, et en cas de création concurrente,
  # relue verrouillée.
  def self.locked_for(tenant)
    # Chaîne globale : l'ancre est garantie AVANT toute lecture verrouillante. Un FOR UPDATE sur une
    # ligne absente poserait un verrou d'intervalle que l'INSERT d'ensure_global! (autre connexion) attendrait, sans que
    # le détecteur d'interblocage le voie (attente de 50 s).
    ensure_global! if tenant.nil? && !where(tenant_id: nil).exists?
    scope = tenant ? lock.where(tenant_id: tenant.id) : lock.where(tenant_id: nil).order(:id)
    scope.first || create!(tenant_id: tenant&.id)
  rescue ActiveRecord::RecordNotUnique
    scope.first!
  end

  # Ancre de la chaîne globale (contre-G5 SECU-06) : l'index unique ne couvre pas tenant_id NULL, elle est donc créée
  # hors concurrence (seeds, installation) ; à défaut, ici, sur une connexion À PART (autocommit, hors de la
  # transaction en cours) et sous un verrou applicatif court, le temps d'un INSERT … WHERE NOT EXISTS : une seconde
  # ligne globale ne naît jamais, et la lecture verrouillante qui suit voit la ligne validée.
  def self.ensure_global!
    conn = connection_pool.checkout
    name = conn.quote("seuil_audit_global_anchor_#{conn.current_database}")
    raise "création de l'ancre globale impossible" unless conn.select_value("SELECT GET_LOCK(#{name}, 10)").to_i == 1

    begin
      conn.execute(<<~SQL)
        INSERT INTO audit_anchors (tenant_id, events_count, last_digest, created_at, updated_at)
        SELECT NULL, 0, NULL, NOW(6), NOW(6) FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM audit_anchors WHERE tenant_id IS NULL)
      SQL
    ensure
      conn.execute("SELECT RELEASE_LOCK(#{name})")
    end
  ensure
    connection_pool.checkin(conn) if conn
  end
end
