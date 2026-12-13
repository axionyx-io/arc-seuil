# frozen_string_literal: true

module Guest
  # Questionnaire de pré-visite et dépôt de documents (VIS-13) par le lien « questionnaire » d'un visiteur (SECU-09 :
  # signé, à usage limité, expirant à l'heure de la visite). Chaque envoi consomme un usage ; un envoi refusé ne le
  # consomme pas. Réponse sans donnée : ce qui est déposé, par clé de demande.
  class QuestionnairesController < BaseController
    rescue_from PreVisitQuestionnaire::Invalid do |error|
      render json: { error: "invalid", fields: error.errors }, status: :unprocessable_content
    end
    # Décodage des images saturé (ImageBudget::Busy) : rien n'est écrit, le lien n'est pas consommé ; à réessayer.
    rescue_from ImageBudget::Busy do
      response.set_header("Retry-After", ImageBudget::ACQUIRE_TIMEOUT.to_s)
      render json: { error: "busy", fields: { "_base" => t("app.uploads_busy") } }, status: :service_unavailable
    end

    def create
      return render(json: { error: "not_found" }, status: :not_found) unless current_link.purpose == "questionnaire" && participation

      questionnaire = PreVisitQuestionnaire.new(participation)
      ActiveRecord::Base.transaction do
        questionnaire.submit!(answers: answers, files: files)
        current_link.consume!
      end
      render json: { questionnaire: questionnaire.present(I18n.locale).slice(:documents, :submitted_at) }, status: :created
    end

    private

    def participation
      @participation ||= current_link.visitor && current_link.visit.visit_visitors.find_by(visitor_id: current_link.visitor_id)
    end

    # Valeurs scalaires des seuls champs du type ; fichiers sous documents[clé].
    def answers
      raw = params[:answers]
      raw.is_a?(ActionController::Parameters) ? raw.permit(*participation.visit.visitor_type.form_fields.map(&:key)).to_h : {}
    end

    def files
      raw = params[:documents]
      return {} unless raw.is_a?(ActionController::Parameters)

      raw.to_unsafe_h.select { |_, value| value.is_a?(ActionDispatch::Http::UploadedFile) }
    end
  end
end
