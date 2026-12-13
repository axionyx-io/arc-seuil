# frozen_string_literal: true

module App
  # Jetons d'API de l'entité (INT-08) : émission (clair montré une seule fois) et révocation.
  class ApiTokensController < BaseController
    after_action :verify_policy_scoped, only: :index

    # Un rôle sans « paramétrage » reçoit un refus net (403), pas une liste vide (revue du 12/11, T16).
    def index
      authorize ApiToken
      tokens = policy_scope(ApiToken).order(:name)
      render json: { api_tokens: tokens.map { |t| token_json(t) } }
    end

    def create
      authorize ApiToken
      record, token = ApiToken.issue!(tenant: current_tenant, name: params.require(:name), scopes: Array(params[:scopes].presence || %w[read]),
                                      expires_at: params[:expires_at].presence, created_by: current_user)
      Seuil::Audit.record("api_token.issued", subject: record, after: { "name" => record.name, "scopes" => record.scopes })
      render json: { api_token: token_json(record), token: token }, status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: { error: "invalid", details: e.record.errors.full_messages }, status: :unprocessable_content
    end

    def destroy
      record = policy_scope(ApiToken).find_by_public_id!(params[:id])
      authorize record
      record.revoke!
      Seuil::Audit.record("api_token.revoked", subject: record, before: { "name" => record.name })
      render json: { api_token: token_json(record) }
    end

    private

    def token_json(token)
      { public_id: token.public_id, name: token.name, scopes: token.scopes, expires_at: token.expires_at, revoked_at: token.revoked_at,
        last_used_at: token.last_used_at }
    end
  end
end
