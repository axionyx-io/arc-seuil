# frozen_string_literal: true

module App
  module Admin
    # Panne SIMULÉE du contrôle d'accès ou de la messagerie (INT-02, INT-03, REC-05/06 ; simulation démo, consigne d'Axionyx
    # du 27/11) : instance de démonstration SEULEMENT (introuvable ailleurs, même pour un administrateur), entité
    # courante seulement. Journalisée (demo.outage_started / demo.outage_ended). Au rétablissement du contrôle d'accès,
    # la file de reprise des badges repart aussitôt.
    class DemoOutagesController < BaseController
      def update
        authorize current_tenant, :settings?
        raise ActiveRecord::RecordNotFound unless DemoOutage.allowed?

        domain = params[:domain].to_s
        return render(json: { error: "invalid" }, status: :unprocessable_content) unless DemoOutage::DOMAINS.include?(domain)

        resumed = DemoOutage.set!(current_tenant, domain, down: ActiveModel::Type::Boolean.new.cast(params[:down]) == true)
        render json: { demo_outages: DemoOutage.state(current_tenant), resumed: resumed }
      end
    end
  end
end
