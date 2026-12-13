# frozen_string_literal: true

module ApplicationCable
  # Connexion temps réel du back-office (REC-02, URG-03) : même cookie de session signé que /app, session encore
  # valable, utilisateur actif, entité choisie active ; sinon connexion refusée. Une seule identité, la session :
  # la déconnexion, l'expiration et la désactivation d'un compte ferment ses connexions (Session#disconnect_cable!).
  class Connection < ActionCable::Connection::Base
    identified_by :current_session

    def connect
      session = Session.authenticate(cookies.signed[App::BaseController::SESSION_COOKIE])
      reject_unauthorized_connection unless session&.user&.active && session.tenant&.active

      self.current_session = session
    end
  end
end
