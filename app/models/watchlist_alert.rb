# frozen_string_literal: true

# Alerte de la liste de surveillance (SEC-02) : un visiteur pré-annoncé (trigger « visit ») ou arrivé (« arrival »)
# correspond, strictement ou de façon approchante, à une entrée de la liste de l'entité. Visible de watchlist.manage
# seulement ; aucune donnée personnelle stockée ici (références seulement). État : ouverte, levée (fausse alerte),
# confirmée.
class WatchlistAlert < ApplicationRecord
  include TenantScoped
  include HasPublicId

  TRIGGERS = %w[visit arrival].freeze
  # « uncheckable » (lot du 11/12) : nom du visiteur impossible à comparer (sans lettre ni chiffre) ; aucune entrée liée.
  MATCH_KINDS = %w[strict approximate uncheckable].freeze
  STATES = %w[open cleared confirmed].freeze

  belongs_to :watchlist_entry, optional: true
  belongs_to :visitor, optional: true
  belongs_to :visit, optional: true
  belongs_to :check_in, optional: true
  belongs_to :handled_by, class_name: "User", optional: true

  validates :trigger, inclusion: { in: TRIGGERS }
  validates :match_kind, inclusion: { in: MATCH_KINDS }
  # Point 2 de la fiche V2 (B2) : ce qui a correspondu, la fiche du contact ou ce qui a été déclaré à la borne.
  validates :matched_on, inclusion: { in: %w[card declared] }, allow_nil: true
  validates :entry_kind, inclusion: { in: WatchlistEntry::KINDS }
  validates :state, inclusion: { in: STATES }

  scope :open, -> { where(state: "open") }

  def banned? = entry_kind == "banned"

  # Correspondance avec la liste partagée d'une autre entité du site (SEC-04) : rien de l'entrée de l'autre n'est gardé.
  def shared? = shared_source_tenant_id.present?

  def shared_source_name
    shared? ? Tenant.find_by(id: shared_source_tenant_id)&.name : nil # table globale des entités
  end
end
