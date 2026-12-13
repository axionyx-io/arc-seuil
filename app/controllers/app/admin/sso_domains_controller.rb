# frozen_string_literal: true

module App
  module Admin
    # Domaines de connexion du fournisseur OIDC (INT-09) : ajout (enregistrement TXT à publier), preuve DNS, retrait.
    # Un domaine déjà annoncé par une autre entité est refusé sans dire laquelle (« taken »).
    class SsoDomainsController < BaseController
      before_action { authorize SsoProvider, :manage? }

      def create
        provider = SsoProvider.find_by!(tenant: current_tenant)
        domain = provider.domains.create!(domain: params.expect(:domain))
        Seuil::Audit.record("sso.domain_added", subject: provider, after: { "domain" => domain.domain })
        SsoChangeAlert.deliver("domain_added", domain: domain.domain)
        render json: { id: domain.public_id, domain: domain.domain, txt_name: domain.txt_name, txt_value: domain.challenge }, status: :created
      rescue ActiveRecord::RecordNotUnique
        render json: { error: "invalid", reason: "taken" }, status: :unprocessable_content
      rescue ActiveRecord::RecordInvalid => e
        raise unless e.record.errors.of_kind?(:domain, :taken)

        render json: { error: "invalid", reason: "taken" }, status: :unprocessable_content
      end

      def verify
        domain = SsoDomain.find_by_public_id!(params[:id])
        return render(json: { error: "invalid", reason: "dns_proof_missing" }, status: :unprocessable_content) unless domain.verified? || domain.dns_proof?

        domain.verify!(by: "dns") unless domain.verified?
        render json: { id: domain.public_id, verified_at: domain.verified_at.iso8601 }
      end

      def destroy
        domain = SsoDomain.find_by_public_id!(params[:id])
        Seuil::Audit.record("sso.domain_removed", subject: domain.sso_provider, before: { "domain" => domain.domain })
        domain.destroy!
        SsoChangeAlert.deliver("domain_removed", domain: domain.domain)
        head :no_content
      end
    end
  end
end
