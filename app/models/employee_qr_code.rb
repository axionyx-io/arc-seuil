# frozen_string_literal: true

# QR personnel d'un collaborateur pour pointer sa présence (OPT-02), par entité : le QR porte un jeton signé
# (QrToken, finalité :employee) qui désigne CETTE ligne, jamais l'utilisateur ; le renouveler révoque le précédent.
class EmployeeQrCode < ApplicationRecord
  include TenantScoped
  include HasPublicId

  VALIDITY = 1.year

  belongs_to :user

  validates :issued_at, presence: true

  scope :active, -> { where(revoked_at: nil) }

  def active? = revoked_at.nil? && issued_at + VALIDITY > Time.current

  # Nouveau QR du collaborateur : tout QR précédent est révoqué dans la même transaction.
  def self.issue!(user)
    transaction do
      active.where(user: user).find_each { |code| code.update!(revoked_at: Time.current) }
      create!(user: user, issued_at: Time.current)
    end
  end

  def token = QrToken.employee(self)
end
