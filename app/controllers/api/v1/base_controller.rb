# frozen_string_literal: true

module Api
  module V1
    # API publique (INT-08, ADR-0020) : JSON seulement, jeton Bearer par entité (empreinte en base),
    # portées read/write, aucune session ni cookie, erreurs normalisées.
    class BaseController < ActionController::API
      include Pundit::Authorization

      before_action :set_request_context
      before_action :authenticate_token!

      rescue_from ActiveRecord::RecordNotFound do
        render json: { error: "not_found" }, status: :not_found
      end

      rescue_from Pundit::NotAuthorizedError do
        render json: { error: "forbidden" }, status: :forbidden
      end

      private

      def set_request_context
        Current.request_id = request.request_id
        Current.ip = request.remote_ip
        Current.user_agent = request.user_agent
      end

      def authenticate_token!
        token = CrossTenant::Authentication.api_token(bearer_token)
        return render(json: { error: "unauthorized" }, status: :unauthorized) if token.nil? || !token.tenant.active

        Current.api_token = token
        Current.tenant = token.tenant
        token.touch_used!
      end

      def require_scope!(scope)
        return if Current.api_token.scope?(scope)

        render json: { error: "insufficient_scope", required: scope.to_s }, status: :forbidden
      end

      def bearer_token
        request.authorization.to_s.delete_prefix("Bearer ").strip.presence
      end
    end
  end
end
