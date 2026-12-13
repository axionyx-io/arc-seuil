# frozen_string_literal: true

module Seuil
  module Adapters
    module Teams
      # Notification dans Microsoft Teams (INT-10, NOT-06 — Could) : l'avis d'arrivée d'un visiteur posté à l'hôte qui
      # l'a choisi (« Mes notifications », NOT-05). Le destinataire est désigné par son adresse Microsoft 365 (UPN,
      # l'e-mail de l'annuaire) ; le texte est court et minimal (NOT-04). Toujours appelé en job (TeamsDeliveryJob).
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end

        MAX_LENGTH = 1000

        # Poste un message à un utilisateur ; retourne un MessageRef.
        def post(recipient:, text:)
          raise NotImplementedError
        end

        def healthy?
          raise NotImplementedError
        end

        private

        def checked!(recipient, text)
          raise Error, "destinataire invalide" unless recipient.to_s.match?(/\A[^@\s]{1,64}@[^@\s]{1,255}\z/)
          raise Error, "message vide" if text.to_s.strip.empty?
          raise Error, "message trop long" if text.to_s.length > MAX_LENGTH
        end
      end
    end
  end
end
