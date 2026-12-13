# frozen_string_literal: true

module App
  # Hôtes de l'entité (annuaire, 3 lettres dans un mot) pour la réception qui pré-enregistre une visite pour un
  # collègue (VIS-02) ; jamais d'e-mail ni de téléphone.
  class HostsController < BaseController
    def index
      authorize Visit, :create_any?
      hosts = TenantDirectory.new(current_tenant).search(params[:q], limit: 10)
      render json: { hosts: hosts.map(&:to_h) }
    rescue Seuil::Adapters::Directory::Base::Unavailable
      render json: { error: "directory_unavailable" }, status: :service_unavailable
    end
  end
end
