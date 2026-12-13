# frozen_string_literal: true

module KioskApp
  # Saisie d'un visiteur sans rendez-vous envoyée avant l'arrivée (écran du règlement, réponse d'identification) : identité
  # (prénom, nom, e-mail, entreprise) et réponses aux champs du type, valeurs scalaires seulement. Sert à rejouer le même
  # chemin que l'arrivée (KioskArrival.replay_for). Le jeton « returning » se lit par KioskApp::ReturningParam (lot A).
  module WalkInAnswers
    private

    def walk_in_identity
      identity = params[:identity]
      identity.is_a?(ActionController::Parameters) ? identity.permit(:first_name, :last_name, :email, :company).to_h.transform_values { |v| v.to_s.first(200) } : {}
    end

    def walk_in_answers(visitor_type)
      answers = params[:answers]
      custom = answers.is_a?(ActionController::Parameters) ? answers.permit(*visitor_type.form_fields.map(&:key)).to_h : {}
      custom.merge(walk_in_identity)
    end
  end
end
