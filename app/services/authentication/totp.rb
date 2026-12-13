# frozen_string_literal: true

module Authentication
  # Deuxième facteur (SECU-03) : TOTP (RFC 6238) ou code de secours à usage unique. Compte local de secours, et comptes de
  # l'annuaire quand une de leurs entités exige la double authentification (2FA tous comptes, ajout Axionyx 27/11).
  module Totp
    ISSUER = "Arc Seuil"
    BACKUP_CODES = 10
    DRIFT = 30

    module_function

    # Active le TOTP : retourne [uri otpauth à encoder en QR, codes de secours en clair (montrés une fois)].
    def enable!(user)
      secret = ROTP::Base32.random
      [ provisioning_uri(user, secret), enroll!(user, secret) ]
    end

    # Enregistre un secret déjà choisi (enrôlement confirmé par un code, ou secret de démonstration) ; retourne les codes
    # de secours en clair, jamais gardés : seule leur empreinte est enregistrée, chiffrée.
    def enroll!(user, secret)
      codes = Array.new(BACKUP_CODES) { SecureRandom.alphanumeric(10).downcase }
      user.update!(otp_secret: secret, otp_backup_codes: JSON.generate(codes.map { |c| Digest::SHA256.hexdigest(c) }),
                   otp_enabled_at: Time.current, otp_last_used_at: nil)
      codes
    end

    def provisioning_uri(user, secret) = ROTP::TOTP.new(secret, issuer: ISSUER).provisioning_uri(user.login)

    # Code saisi pendant l'enrôlement, contre le secret encore en attente (rien n'est écrit) ; horodatage du pas accepté.
    def verify_pending(secret, code)
      code = normalize(code)
      return nil if secret.blank? || !code.match?(/\A\d{6}\z/)

      ROTP::TOTP.new(secret, issuer: ISSUER).verify(code, drift_behind: DRIFT)
    end

    def verify(user, code)
      code = normalize(code)
      return false if code.blank? || !user.otp_enabled?

      # Sous verrou de ligne : deux saisies simultanées du même code (ou du même code de secours) n'en font passer qu'une.
      user.with_lock { verify_totp(user, code) || consume_backup_code(user, code) }
    end

    def verify_totp(user, code)
      last = user.otp_last_used_at
      timestamp = ROTP::TOTP.new(user.otp_secret, issuer: ISSUER).verify(code, drift_behind: DRIFT, after: last&.to_i)
      return false if timestamp.nil?

      user.update_column(:otp_last_used_at, Time.zone.at(timestamp)) # rubocop:disable Rails/SkipsModelValidations
      true
    end

    # Comparaison à temps constant sur chaque empreinte (aucune sortie anticipée selon la position du code).
    def consume_backup_code(user, code)
      digest = Digest::SHA256.hexdigest(code.downcase)
      codes = JSON.parse(user.otp_backup_codes.presence || "[]")
      match = codes.select { |candidate| ActiveSupport::SecurityUtils.secure_compare(candidate, digest) }
      return false if match.empty?

      user.update!(otp_backup_codes: JSON.generate(codes - match))
      true
    end

    def normalize(code) = code.to_s.strip.delete(" ")
  end
end
