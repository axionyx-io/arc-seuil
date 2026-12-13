# frozen_string_literal: true

module Guest
  # Liste de tâches de l'intervenant confirmée à l'avance par lien (VIS-11) : lien « sign » d'un visiteur, sans le
  # consommer (la signature du règlement, elle, le consomme) ; confirmation « via link » journalisée. Au kiosque,
  # l'écran des tâches est alors sauté.
  class TasksController < BaseController
    def create
      unless current_link.purpose == "sign" && current_link.visitor
        return render json: { error: "not_found" }, status: :not_found
      end

      ids = Array(params[:tasks]).map(&:to_s).grep(/\At\d{1,2}\z/)
      missing = TaskList.confirm!(TaskList.for(current_link.visit, current_link.visitor), ids, via: "link")
      render json: { confirmed: ids.size, missing_required: missing.size }, status: :created
    end
  end
end
