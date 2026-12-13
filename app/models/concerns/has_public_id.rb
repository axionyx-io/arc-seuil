# frozen_string_literal: true

# Identifiant public UUID v7 exposé dans les URL et l'API à la place de l'id séquentiel (ADR-0004).
module HasPublicId
  extend ActiveSupport::Concern

  UUID_FORMAT = /\A[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

  included do
    before_validation :assign_public_id, on: :create
    validates :public_id, presence: true, uniqueness: true, format: { with: UUID_FORMAT }
    attr_readonly :public_id
  end

  class_methods do
    def find_by_public_id!(public_id)
      find_by!(public_id: public_id.to_s)
    end

    def find_by_public_id(public_id)
      find_by(public_id: public_id.to_s)
    end
  end

  def to_param
    public_id
  end

  private

  def assign_public_id
    self.public_id ||= SecureRandom.uuid_v7
  end
end
