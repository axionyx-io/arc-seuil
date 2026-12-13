# frozen_string_literal: true

module Seuil
  module Adapters
    module Teams
      # Référence d'un message remis à Teams.
      MessageRef = Data.define(:id, :status)
    end
  end
end
