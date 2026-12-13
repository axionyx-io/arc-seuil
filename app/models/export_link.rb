# frozen_string_literal: true

# Lien signé d'un export programmé (STA-06) : jeton aléatoire (empreinte HMAC en base), 7 jours, 3 téléchargements ;
# il n'ouvre l'export qu'à la session de son destinataire (SECU-09 : le lien seul ne suffit jamais).
class ExportLink < ApplicationRecord
  include TenantScoped

  TTL = 7.days
  USES = 3

  belongs_to :scheduled_export

  def self.digest(token) = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, "export_link:#{token}")

  def self.issue!(scheduled_export, from, to)
    token = SecureRandom.urlsafe_base64(32)
    [ create!(scheduled_export: scheduled_export, token_digest: digest(token), period_from: from, period_to: to, uses_left: USES,
              expires_at: TTL.from_now), token ]
  end

  # Un téléchargement de moins, sous condition (deux clics simultanés ne font jamais un quatrième usage).
  def consume!
    self.class.where(id: id).where("uses_left > 0").where(expires_at: Time.current..).update_all("uses_left = uses_left - 1") == 1 # rubocop:disable Rails/SkipsModelValidations
  end
end
