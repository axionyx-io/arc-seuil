# frozen_string_literal: true

module Api
  module V1
    # Identité du jeton : qui suis-je, pour quelle entité, avec quelles portées.
    class PingsController < BaseController
      def show
        render json: {
          product: "seuil", version: Seuil::VERSION,
          tenant: { public_id: Current.tenant.public_id, name: Current.tenant.name },
          token: { name: Current.api_token.name, scopes: Current.api_token.scopes },
          time: Time.current.iso8601
        }
      end
    end
  end
end
