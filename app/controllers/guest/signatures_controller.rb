# frozen_string_literal: true

module Guest
  # Signature des règlements à l'avance par lien (VIS-05) : le lien désigne le visiteur et la visite, il est à
  # usage unique et expire ; même contrôle que le kiosque (PolicySigning : PNG ré-encodé, version affichée, langue),
  # signature « via link », sans passage. Au kiosque, l'écran du règlement sera alors sauté (KIO-05).
  class SignaturesController < BaseController
    def create
      unless current_link.purpose == "sign" && current_link.visitor
        return render json: { error: "not_found" }, status: :not_found
      end
      # Signature à l'avance coupée par l'entité (V2 point 7) : le lien ne sert plus qu'aux tâches ; signer répond comme un
      # lien expiré, le règlement se signe à la tablette.
      return render(json: { error: "gone" }, status: :gone) unless Current.tenant.policy_presign_enabled?

      visit = current_link.visit
      signing = PolicySigning.new(site_tenant: visit.site.site_tenant_for(Current.tenant), visitor_for_dispense: current_link.visitor,
                                  image: params[:signature].is_a?(String) ? params[:signature] : nil, accepted: accepted, locale: I18n.locale)
      ActiveRecord::Base.transaction do
        current_link.consume! # verrou sur le lien d'abord : deux envois simultanés ne signent jamais deux fois
        signing.record!(visitor: current_link.visitor, via: "link")
      end
      render json: { signed: signing.policies.size }, status: :created
    rescue KioskArrival::Invalid => e
      render json: { error: "invalid", fields: e.errors }, status: :unprocessable_content
    rescue ActiveRecord::RecordInvalid
      render json: { error: "gone" }, status: :gone
    end

    private

    def accepted
      list = params[:policies]
      list.is_a?(Array) ? list.select { |p| p.is_a?(ActionController::Parameters) }.map { |p| p.permit(:id, :version).to_h } : []
    end
  end
end
