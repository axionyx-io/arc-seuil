# frozen_string_literal: true

module Seuil
  module Adapters
    module AccessControl
      # Personne créée dans le contrôle d'accès pour un visiteur.
      Person = Data.define(:external_ref, :first_name, :last_name, :company)
    end
  end
end
