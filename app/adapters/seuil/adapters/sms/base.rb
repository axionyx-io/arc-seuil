# frozen_string_literal: true

module Seuil
  module Adapters
    module Sms
      # Passerelle SMS (INT-12, NOT-07 — Could) : rappels, Wi-Fi, évacuation. Fournisseur à choisir par Axionyx (Q6) :
      # le connecteur `gateway` suit un contrat (config/sms_contract.yml) que l'on adapte au fournisseur retenu sans
      # toucher au cœur ; il est réglable par entité (Tenant#settings, « adapters » → « sms »).
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end

        # Un SMS d'Arc Seuil tient en deux segments au plus (contenu minimal, NOT-04).
        MAX_LENGTH = 320

        # Envoie un SMS ; retourne un MessageRef (statut « queued », « sent », « delivered » ou « failed »).
        def send_sms(to:, body:)
          raise NotImplementedError
        end

        # Relit le statut de remise d'un SMS (suivi de remise) ; « unknown » si la passerelle ne le connaît pas.
        def status(message_ref)
          raise NotImplementedError
        end

        def healthy?
          raise NotImplementedError
        end

        private

        # Destinataire E.164 et texte court, vérifiés avant tout appel : jamais le numéro ni le texte dans l'erreur.
        # Indicatif hors de la liste permise (fraude au pompage, IRSF) : refusé ici aussi, même si l'appelant l'a laissé
        # passer.
        def checked!(to, body, default_country_code: "41", allowed_codes: PhoneNumber.allowed_codes)
          number = PhoneNumber.e164(to, default_country_code: default_country_code)
          raise Error, "numéro invalide" if number.nil?
          raise Error, "indicatif non autorisé" unless PhoneNumber.country_allowed?(number, allowed_codes)
          raise Error, "message vide" if body.to_s.strip.empty?
          raise Error, "message trop long (#{MAX_LENGTH} caractères au plus)" if body.to_s.length > MAX_LENGTH

          number
        end
      end
    end
  end
end
