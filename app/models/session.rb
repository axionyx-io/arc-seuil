# frozen_string_literal: true

# Session du back-office : cookie signé portant un jeton dont seule l'empreinte est stockée.
# Table globale (l'utilisateur choisit son entité après connexion ; tenant_id = choix courant).
class Session < ApplicationRecord
  include TokenDigestable

  TTL = 12.hours

  belongs_to :user
  belongs_to :tenant, optional: true

  scope :alive, -> { where("expires_at > ?", Time.current) }

  # Crée la session et retourne [session, jeton en clair] ; le jeton ne sera plus jamais lisible.
  def self.open!(user, ip: nil, user_agent: nil)
    token = generate_token
    session = create!(user: user, token_digest: digest_token(token), ip: ip, user_agent: user_agent&.first(255),
                      expires_at: TTL.from_now)
    [ session, token ]
  end

  def self.authenticate(token)
    alive.find_by_token(:token_digest, token)
  end

  def expired?
    expires_at.past?
  end

  # Ferme les connexions temps réel ouvertes avec cette session (déconnexion, compte désactivé : REC-02, URG-03).
  def disconnect_cable!
    ActionCable.server.remote_connections.where(current_session: self).disconnect
  end
end
