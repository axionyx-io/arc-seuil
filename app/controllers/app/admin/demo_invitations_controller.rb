# frozen_string_literal: true

module App
  module Admin
    # Invitation Outlook simulée (VIS-15, INT-11) : instance de démonstration SEULEMENT (introuvable ailleurs, même pour un
    # administrateur). L'administrateur connecté est l'organisateur ; la proposition « non authentifiée » apparaît dans
    # ses Visites comme une invitation reçue par la boîte dédiée. Journalisée par la chaîne de lecture (invitation.received).
    class DemoInvitationsController < BaseController
      def create
        authorize current_tenant, :settings?
        raise ActiveRecord::RecordNotFound unless Seuil::Demo.enabled?

        attrs = params.expect(invitation: [ :subject, :starts_at, :duration_min, { guests: [ %i[name email] ] } ])
        starts_at = parse_time(attrs[:starts_at])
        result = DemoInvitation.submit!(user: current_user, subject: attrs[:subject], starts_at: starts_at,
                                        duration_min: attrs[:duration_min], guests: attrs[:guests].to_a.map(&:to_h))
        return render(json: { error: "invalid", details: [ t("app.demo_invitation.duplicate") ] }, status: :unprocessable_content) unless result.is_a?(InboundInvitation)

        render json: { invitation: { subject: result.subject, authenticated: result.sender_authenticated } }, status: :created
      rescue DemoInvitation::Invalid => e
        render json: { error: "invalid", fields: { e.message => t("app.demo_invitation.invalid") } }, status: :unprocessable_content
      end

      private

      # Heure saisie dans le fuseau du site par défaut de l'entité (comme une visite).
      def parse_time(value)
        zone = default_site(current_tenant.sites.to_a)&.zone || Time.zone
        zone.iso8601(value.to_s)
      rescue ArgumentError
        nil
      end
    end
  end
end
