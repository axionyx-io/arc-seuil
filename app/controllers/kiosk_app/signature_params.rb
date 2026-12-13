# frozen_string_literal: true

module KioskApp
  # Signature transmise avec une arrivée (KIO-05) : image PNG en data URL et règlements affichés (id, version) ;
  # consignes de sécurité vues (KIO-12).
  module SignatureParams
    private

    def signature_params
      policies = params[:policies]
      accepted = policies.is_a?(Array) ? policies.select { |p| p.is_a?(ActionController::Parameters) }.map { |p| p.permit(:id, :version).to_h } : []
      { image: params[:signature].is_a?(String) ? params[:signature] : nil, policies: accepted }
    end

    # Consignes de sécurité vues jusqu'au bout à l'écran « safety » (KIO-12), déclaré par la tablette avec l'arrivée.
    # Photo du visiteur (KIO-11) : JPEG en data URL et consentement explicite ; ignorée sans consentement.
    def photo_params
      { image: params[:photo].is_a?(String) ? params[:photo] : nil,
        consent: ActiveModel::Type::Boolean.new.cast(params[:photo_consent]) == true }
    end

    def safety_viewed?
      ActiveModel::Type::Boolean.new.cast(params[:safety_viewed]) == true
    end
  end
end
