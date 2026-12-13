# frozen_string_literal: true

module Seuil
  module Adapters
    module Printing
      # Travail d'impression et son statut.
      JobRef = Data.define(:id, :printer, :status)
    end
  end
end
