# frozen_string_literal: true

module KioskApp
  # Liste de tâches de l'intervenant (VIS-11) à confirmer au kiosque : pour un pré-annoncé, celles de sa visite (par son
  # jeton d'arrivée) ; pour un visiteur sans rendez-vous, le modèle de son type. Libellés dans la langue du visiteur,
  # tâches désignées par leur rang ; liste vide si rien n'est à confirmer. La confirmation part avec l'arrivée.
  class TasksController < BaseController
    include TenantScoped

    allow_preview :pending
    allow_remote :pending # KIO-14

    rescue_from QrToken::Rejected do
      render json: { error: "not_found" }, status: :not_found
    end

    def pending
      tasks = if params[:token].present?
        participation = KioskAnnouncedArrival.new(site: current_site, kiosk: current_kiosk, tenant: chosen_tenant, token: params[:token])
                                             .resolve!.visit_visitor
        TaskList.present(TaskList.for(participation.visit, participation.visitor))
      else
        TaskList.present_templates(Journey::Listing.find!(params.expect(:visitor_type), chosen_site_tenant))
      end
      render json: { tasks: tasks.reject { |task| task[:confirmed] } }
    end
  end
end
