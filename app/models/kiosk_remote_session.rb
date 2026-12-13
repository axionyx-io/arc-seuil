# frozen_string_literal: true

# Session d'enregistrement sans contact (KIO-14) : une tablette affiche un QR qui ouvre /visit/kiosk?token=… sur le
# téléphone du visiteur ; le téléphone fait le parcours du kiosque en son nom (Current.kiosk), avec les seules actions
# du parcours d'arrivée. Règles :
# - jeton aléatoire de 32 octets (empreinte HMAC en base), valable 10 minutes à partir de l'affichage, et 20 minutes
#   au plus une fois le parcours commencé ; au plus 3 QR vivants par tablette ;
# - le premier téléphone qui l'ouvre le lie (cookie aléatoire HttpOnly, empreinte en base) : le même QR scanné ensuite
#   par un autre téléphone est refusé ;
# - usage unique : l'arrivée enregistrée le consomme ; plus rien ne passe ensuite ;
# - kiosque révoqué ou désactivé : refusé. Le motif d'un refus est journalisé, la réponse reste neutre.
class KioskRemoteSession < ApplicationRecord
  TTL = 10.minutes
  JOURNEY_MAX = 20.minutes
  MAX_LIVE = 3
  PHONE_COOKIE = :seuil_kiosk_remote

  Rejected = Class.new(StandardError) do
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super("session sans contact refusée : #{reason}")
    end
  end

  belongs_to :kiosk

  scope :live, -> { where(used_at: nil).where(expires_at: Time.current..) }

  def self.digest(value) = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, "kiosk_remote:#{value}")

  # Nouveau QR pour la tablette : [session, jeton en clair].
  def self.issue!(kiosk, now: Time.current)
    kiosk.with_lock do
      where(kiosk: kiosk).live.order(created_at: :desc, id: :desc).offset(MAX_LIVE - 1).each { |old| old.update!(expires_at: now) } # les plus anciens
      token = SecureRandom.urlsafe_base64(32)
      [ create!(kiosk: kiosk, token_digest: digest(token), expires_at: now + TTL), token ]
    end
  end

  # Ouverture par le téléphone : lie la session au cookie du téléphone (créé s'il n'existe pas) ; rend [session, cookie].
  def self.open!(token, phone_cookie, now: Time.current)
    session = find_by(token_digest: digest(token.to_s)) || raise(Rejected, "invalid")
    session.with_lock do
      session.check!(now)
      cookie = phone_cookie.presence || SecureRandom.urlsafe_base64(24)
      if session.phone_digest.nil?
        session.update!(phone_digest: digest(cookie), opened_at: now, expires_at: now + JOURNEY_MAX)
      elsif session.phone_digest != digest(cookie)
        raise Rejected, "other_phone"
      end
      [ session, cookie ]
    end
  end

  # Requête du téléphone (/kiosk/*, en-tête X-Seuil-Remote) : session ouverte par CE téléphone, vivante.
  def self.authenticate!(token, phone_cookie, now: Time.current)
    session = find_by(token_digest: digest(token.to_s)) || raise(Rejected, "invalid")
    session.check!(now)
    raise Rejected, "not_opened" if session.phone_digest.nil?
    raise Rejected, "other_phone" unless phone_cookie.present? && session.phone_digest == digest(phone_cookie)

    session
  end

  def check!(now)
    raise Rejected, "used" if used_at
    raise Rejected, "expired" if expires_at <= now
    raise Rejected, "kiosk" unless kiosk.active?
  end

  # Consommée par l'arrivée enregistrée (une seule fois, sous condition).
  def consume!(now: Time.current)
    self.class.where(id: id, used_at: nil).update_all(used_at: now, updated_at: now) == 1 # rubocop:disable Rails/SkipsModelValidations
  end
end
