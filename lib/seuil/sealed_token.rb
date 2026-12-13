# frozen_string_literal: true

module Seuil
  # Jetons remis à la borne et au visiteur (QR d'arrivée, de sortie, d'employé ; hôte choisi à la borne ; aperçu de la
  # borne ; lien du pass visiteur), CHIFFRÉS et authentifiés (AES-256-GCM, ActiveSupport::MessageEncryptor), plus
  # seulement signés (cadre d'Axionyx du 28/11 20h4x) : un jeton message_verifier se
  # décode en base64 et laisse lire son contenu (login d'annuaire de l'hôte, identifiants publics). Décodé, un jeton
  # scellé ne révèle rien : ni login, ni nom, ni e-mail, ni identifiant, ni finalité, ni échéance (tout est dans le
  # message chiffré ; seuls le vecteur d'initialisation et l'étiquette d'authentification sont à côté).
  #
  # Clé : une par usage (`name`), dérivée de secret_key_base par le générateur de clés de Rails (sel
  # « seuil/sealed-token/<name> ») ; jamais écrite ailleurs. Rotation : changer SECRET_KEY_BASE invalide tous les
  # jetons en cours, exactement comme pour les jetons signés d'avant (QR déjà envoyés à refaire : renvoyer les
  # invitations, réimprimer les QR d'employé) ; docs/exploitation.md.
  #
  # Transition (écriture du nouveau format seulement) : un jeton SIGNÉ émis avant ce changement (deux segments,
  # message_verifier du même nom) reste lu jusqu'à sa propre échéance, avec la même finalité, pour les QR déjà imprimés
  # ou envoyés par e-mail, et AU PLUS jusqu'à LEGACY_SIGNED_UNTIL. Un jeton altéré, d'une autre finalité ou échu est
  # refusé, dans l'un et l'autre format.
  module SealedToken
    # Fin de la transition (G5 finale d'Axionyx du 28/11 22h49, correctif 5) : 30 jours après la mise en ligne des
    # jetons chiffrés (28-29/11/2026). Sans date de fin, un QR d'employé signé d'avant (valable un an) resterait lisible
    # en clair, une fois décodé, jusqu'à fin 2027. À partir de cette date, l'ancien format est refusé comme un jeton
    # invalide : QR d'employé à réimprimer, invitations encore en cours à renvoyer (docs/installation.md). Jamais
    # repoussée sans accord d'Axionyx.
    LEGACY_SIGNED_UNTIL = Time.utc(2026, 12, 29).freeze

    module_function

    def generate(name, data, purpose:, expires_at: nil, expires_in: nil)
      encryptor(name).encrypt_and_sign(data, purpose: purpose.to_s, expires_at: expires_at, expires_in: expires_in)
    end

    # Contenu du jeton pour cette finalité, ou nil (altéré, autre finalité, échu, illisible).
    def read(name, token, purpose:)
      token = token.to_s
      return nil if token.empty?

      sealed(name, token, purpose) || legacy(name, token, purpose)
    end

    # Ancien format signé (base64 standard « -- » empreinte hexadécimale), lu jusqu'à son échéance et au plus jusqu'à
    # LEGACY_SIGNED_UNTIL ; jamais écrit.
    def legacy(name, token, purpose)
      return nil unless Time.current < LEGACY_SIGNED_UNTIL

      Rails.application.message_verifier(name).verified(token, purpose: purpose.to_s)
    rescue ArgumentError, JSON::ParserError
      nil
    end

    def sealed(name, token, purpose)
      encryptor(name).decrypt_and_verify(token, purpose: purpose.to_s)
    rescue ActiveSupport::MessageEncryptor::InvalidMessage, ArgumentError, JSON::ParserError
      nil
    end

    def encryptor(name)
      key = Rails.application.key_generator.generate_key("seuil/sealed-token/#{name}", 32)
      ActiveSupport::MessageEncryptor.new(key, cipher: "aes-256-gcm", serializer: JSON, url_safe: true)
    end
  end
end
