# frozen_string_literal: true

# Événement du journal d'audit (SECU-06) : ajout seul, chaîné par empreinte. Écrit uniquement via
# Seuil::Audit.record ; en base, UPDATE et DELETE sont refusés par des triggers (ADR-0006).
class AuditEvent < ApplicationRecord
  # Actions écrites par le poste sans geste de l'utilisateur (copie hors ligne de la liste d'urgence, DISP-03) : hors de
  # la vue par défaut du journal, affichées sur demande (revue du 12/11, T19). Jamais effacées : ajout seul.
  AUTOMATIC_ACTIONS = %w[emergency.offline_copy].freeze
  include TenantScoped

  encrypts :before, :after

  belongs_to :actor, polymorphic: true, optional: true
  belongs_to :subject, polymorphic: true, optional: true

  validates :action, inclusion: { in: Seuil::Audit::ACTIONS }
  validates :occurred_at, :digest, presence: true

  scope :chronological, -> { order(:id) }

  def tenant_optional?
    true
  end

  # Le sujet et l'acteur d'un événement peuvent avoir disparu au moment où il est écrit (écriture en fin de
  # transaction, après la suppression d'un type de visiteur…) : référence historique, jamais rechargée pour contrôle.
  def validate_tenant_association?(association)
    !%i[subject actor].include?(association.name) && super
  end

  def readonly?
    persisted?
  end

  before_destroy { raise ActiveRecord::ReadOnlyRecord, "audit_events is append-only (SECU-06)" }

  def before_data
    before.present? ? JSON.parse(before) : nil
  end

  def after_data
    after.present? ? JSON.parse(after) : nil
  end

  # Empreinte canonique : ce qui est haché est le clair, pas le chiffré, pour rester vérifiable
  # après une rotation de clé.
  def computed_digest
    payload = [ prev_digest, tenant_id, actor_type, actor_id, action, subject_type, subject_id,
                before, after, ip, request_id, occurred_at&.utc&.iso8601(6) ]
    Digest::SHA256.hexdigest(JSON.generate(payload))
  end
end
