# frozen_string_literal: true

# Liste de surveillance par entité (personnes interdites, VIP) — SEC-01. Chaque consultation est
# journalisée (SEC-03) par les contrôleurs via Seuil::Audit.
class WatchlistEntry < ApplicationRecord
  include TenantScoped
  include HasPublicId
  include SearchableByName

  KINDS = %w[banned vip].freeze

  encrypts :first_name, :last_name, :company, :reason

  has_one_attached :photo

  validates :last_name, presence: true
  validates :kind, inclusion: { in: KINDS }

  # Correspondance stricte ou approchante sur nom + entreprise (SEC-02), calculée en mémoire sur la
  # liste de l'entité (petite par construction).
  def self.matches(first_name:, last_name:, company: nil)
    needle = normalize_name(last_name, first_name)
    strict = with_name(last_name, first_name).to_a
    return strict if strict.any?

    all.select { |entry| entry.name_normalized.present? && similar?(entry.name_normalized, needle) }
  end

  def self.similar?(a, b)
    return false if a.blank? || b.blank?

    DidYouMean::JaroWinkler.distance(a, b) >= 0.92
  end
end
