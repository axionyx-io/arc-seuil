# frozen_string_literal: true

module Seuil
  module Adapters
    module Sms
      # Numéro de destinataire au format E.164 (INT-12) : « +41 79 123 45 67 », « 0041791234567 » ou « 079 123 45 67 »
      # (numéro national, indicatif du pays par défaut) deviennent « +41791234567 ». Rien d'autre n'est envoyé à une
      # passerelle : un numéro qui ne se ramène pas à 8 à 15 chiffres derrière un « + » est refusé.
      module PhoneNumber
        E164 = /\A\+[1-9][0-9]{7,14}\z/
        SEPARATORS = %r{[ ().\/-]}

        module_function

        def e164(raw, default_country_code: "41")
          text = raw.to_s.strip
          text = text.sub(/\A(\+|00)([1-9][0-9]{0,2})\s*\(0\)/, '\\1\\2') # « +49 (0)30 … » : le 0 national tombe
          digits = text.gsub(SEPARATORS, "")
          return nil if digits.empty? || !digits.match?(/\A\+?[0-9]+\z/)

          number = if digits.start_with?("+") then digits
          elsif digits.start_with?("00") then "+#{digits.delete_prefix('00')}"
          elsif digits.start_with?("0") && default_country_code.to_s.match?(/\A[1-9][0-9]{0,2}\z/)
            "+#{default_country_code}#{digits.delete_prefix('0')}"
          end
          number if number&.match?(E164)
        end

        # Indicatifs de pays permis (anti-pompage, fraude IRSF) : réglage de l'entité, sinon celui de la plateforme.
        # Les indicatifs E.164 forment un code préfixe : « +41 » ne peut être le début d'aucun autre indicatif.
        def allowed_codes(tenant = nil)
          own = tenant.respond_to?(:settings) ? tenant.settings&.dig("sms_country_codes") : nil
          Array(own.presence || Seuil.config.dig(:sms_gateway, :allowed_country_codes)).map(&:to_s)
        end

        # Numéro E.164 auquel l'entité peut envoyer un SMS (valide ET indicatif permis), sinon nil.
        def sendable(raw, tenant)
          number = e164(raw, default_country_code: Seuil.config.dig(:sms_gateway, :default_country_code))
          number if number && country_allowed?(number, allowed_codes(tenant))
        end

        # Numéro rappelé au visiteur, masqué : indicatif et deux derniers chiffres seulement,
        # « +41791234567 » → « +41 •• ••• •• 67 » ; jamais le numéro en clair. nil si le numéro n'est pas E.164.
        def masked(number, codes = [])
          return nil unless number.to_s.match?(E164)

          digits = number.to_s.delete_prefix("+")
          code = Array(codes).map(&:to_s).find { |c| c.match?(/\A[1-9][0-9]{0,2}\z/) && digits.start_with?(c) } || digits[0, 2]
          rest = digits.delete_prefix(code)
          hidden = rest[0...-2].tr("0-9", "•")
          groups = rest.length == 9 ? [ hidden[0, 2], hidden[2, 3], hidden[5, 2] ] : hidden.scan(/.{1,3}/)
          "+#{code} #{(groups.reject(&:empty?) + [ rest[-2..] ]).join(' ')}"
        end

        def country_allowed?(number, codes)
          number.to_s.match?(E164) && Array(codes).any? { |code| code.to_s.match?(/\A[1-9][0-9]{0,2}\z/) && number.start_with?("+#{code}") }
        end
      end
    end
  end
end
