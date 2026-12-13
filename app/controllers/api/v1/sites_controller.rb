# frozen_string_literal: true

module Api
  module V1
    # Sites de l'entité du jeton (lecture).
    class SitesController < BaseController
      before_action { require_scope!(:read) }

      def index
        sites = Current.tenant.sites.order(:name)
        render json: { sites: sites.map { |s| site_json(s) } }
      end

      def show
        render json: site_json(Current.tenant.sites.find_by_public_id!(params[:id]))
      end

      private

      def site_json(site)
        { public_id: site.public_id, name: site.name, address: site.address, time_zone: site.time_zone,
          shared: site.shared? }
      end
    end
  end
end
