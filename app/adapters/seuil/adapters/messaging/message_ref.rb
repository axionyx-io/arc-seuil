# frozen_string_literal: true

module Seuil
  module Adapters
    module Messaging
      # Référence d'un message remis au transport (suivi des rejets).
      MessageRef = Data.define(:id, :to, :status)
    end
  end
end
