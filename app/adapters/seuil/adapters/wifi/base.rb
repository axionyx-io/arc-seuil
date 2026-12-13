# frozen_string_literal: true

module Seuil
  module Adapters
    module Wifi
      # Wi-Fi invité (INT-04, NOT-03) : identifiant valable pour la durée de la visite. Le contrôleur
      # réel (Q2) est à brancher par un client ; le cœur n'en connaît que ce contrat.
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end

        # Crée un compte invité ; retourne une Credential (mot de passe en clair, à chiffrer en base).
        def create_guest(label:, valid_from:, valid_until:)
          raise NotImplementedError
        end

        # Le système sait-il révoquer un identifiant avant son échéance ?
        def revocable? = true

        # Révoque le compte invité avant son expiration ; false si rien n'a été révoqué.
        def revoke_guest(external_id)
          raise NotImplementedError
        end

        def healthy?
          raise NotImplementedError
        end
      end
    end
  end
end
