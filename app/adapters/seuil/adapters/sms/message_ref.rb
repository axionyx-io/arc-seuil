# frozen_string_literal: true

module Seuil
  module Adapters
    module Sms
      # Référence d'un SMS remis à la passerelle.
      MessageRef = Data.define(:id, :to, :status)
    end
  end
end
