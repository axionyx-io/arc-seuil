# frozen_string_literal: true

module App
  module Admin
    # Recherche des hôtes de l'entité dans l'annuaire (≥ 3 caractères), pour la règle « hôtes disponibles »
    # d'un site (ADM-03). Jamais d'e-mail ni de téléphone dans la réponse.
    class HostsController < BaseController
      def index
        authorize Site, :index?
        hosts = TenantDirectory.new(current_tenant).search(params[:q], limit: 10)
        render json: { hosts: hosts.map(&:to_h) }
      rescue Seuil::Adapters::Directory::Base::Unavailable
        render json: { error: "directory_unavailable" }, status: :service_unavailable
      end
    end
  end
end
