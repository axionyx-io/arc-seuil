# frozen_string_literal: true

module Seuil
  module Adapters
    module Intranet
      # Annonce publiée et son statut.
      PublicationRef = Data.define(:id, :status)
    end
  end
end
