# frozen_string_literal: true

module ApplicationCable
  # Socle des canaux : contexte d'autorisation (utilisateur, entité de la session, permissions) relu à chaque
  # abonnement. Un canal est une route comme les autres : déclaré et testé dans spec/isolation/channels.yml.
  class Channel < ActionCable::Channel::Base
    private

    def auth_context
      @auth_context ||= AuthContext.new(current_session.user, current_session.tenant)
    end

    # La session peut avoir expiré ou le compte été désactivé depuis l'ouverture du WebSocket.
    def session_valid?
      current_session.reload
      !current_session.expired? && current_session.user.active && current_session.tenant&.active
    rescue ActiveRecord::RecordNotFound
      false
    end
  end
end
