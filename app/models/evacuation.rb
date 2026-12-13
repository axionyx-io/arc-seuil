# frozen_string_literal: true

# Évacuation (réelle ou exercice) d'un site, avec horodatage et appel nominal (URG-02…04).
class Evacuation < ApplicationRecord
  include TenantScoped
  include HasPublicId

  belongs_to :site
  belongs_to :triggered_by, class_name: "User", optional: true
  has_many :roll_call_marks, dependent: :destroy

  validates :started_at, presence: true
  validate { errors.add(:ended_at, :invalid) if ended_at && started_at && ended_at < started_at }

  scope :ongoing, -> { where(ended_at: nil) }

  def ongoing?
    ended_at.nil?
  end
end
