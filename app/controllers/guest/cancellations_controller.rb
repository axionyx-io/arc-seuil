# frozen_string_literal: true

module Guest
  # Annulation de sa venue par le visiteur (VIS-08), par le lien de son invitation : sa participation est annulée,
  # la visite aussi s'il n'en reste aucune ; liens de la participation révoqués ; audit sans IP ni navigateur.
  class CancellationsController < BaseController
    def create
      return render(json: { error: "not_found" }, status: :not_found) unless current_link.purpose == "cancel" && current_link.visitor

      visit = current_link.visit
      Visit.transaction do
        current_link.consume!
        participation = visit.visit_visitors.find_by!(visitor_id: current_link.visitor_id)
        participation.update!(status: "cancelled")
        VisitLink.revoke_for!(visit, visitor: current_link.visitor)
        # Le rendez-vous du visiteur est annulé dans son agenda (V2-6) : SEQUENCE incrémentée dans tous les cas, pour que
        # son CANCEL l'emporte sur la dernière demande reçue ; la visite elle-même n'est annulée qu'au dernier visiteur.
        if visit.visit_visitors.where.not(status: "cancelled").none?
          visit.update!(status: "cancelled", cancelled_at: Time.current, calendar_sequence: visit.calendar_sequence + 1)
        else
          visit.update!(calendar_sequence: visit.calendar_sequence + 1)
        end
        Seuil::Audit.record("visit.cancelled", subject: visit, after: { "scope" => "participant", "by" => "visitor", "participation" => participation.public_id })
      end
      # INT-08 : la visite est annulée (dernier visiteur) ou modifiée (une participation en moins).
      ActsAsTenant.with_tenant(Current.tenant) do
        Webhooks.emit!(visit.status == "cancelled" ? "visit.cancelled" : "visit.updated", visit)
        notify_host!(visit)
        notify_visitor!(visit)
      end
      render json: { cancelled: true }, status: :created
    rescue ActiveRecord::RecordInvalid
      render json: { error: "gone" }, status: :gone
    end

    private

    # L'hôte est prévenu par e-mail (audit neutre du 26/11 : la page le promettait, rien ne partait). Quota atteint ou
    # hôte sans adresse : l'annulation reste faite, l'avis manque (journal de Notifier) ; jamais d'erreur au visiteur.
    def notify_host!(visit)
      host = visit.host_user
      return if host&.email.blank?

      participation = visit.visit_visitors.find_by(visitor_id: current_link.visitor_id)
      Notifier.email(mailer: "HostMailer", action: "visitor_cancelled", to: host.email, locale: visit.tenant.default_locale,
                     visit: visit, params: { visit_visitor: participation })
    rescue Notifier::QuotaReached
      nil
    end

    # Annulation (METHOD:CANCEL, même UID) envoyée au visiteur : le rendez-vous disparaît de son agenda (V2-6, Axionyx
    # 02/12). Toujours l'OCCURRENCE annulée seule (« instance » : RECURRENCE-ID pour une visite d'une série), jamais la
    # série entière : le visiteur reste attendu aux autres dates (décision 1 d'Axionyx, 19h50, M1). Même règle que l'avis à
    # l'hôte : quota atteint ou visiteur sans adresse, l'annulation reste faite.
    def notify_visitor!(visit)
      participation = visit.visit_visitors.includes(:visitor).find_by(visitor_id: current_link.visitor_id)
      return if participation.nil? || participation.visitor.email.blank?

      Notifier.email(mailer: "VisitorMailer", action: "cancelled", to: participation.visitor.email, locale: participation.visitor_locale,
                     visit: visit, params: { visit_visitor: participation, calendar: [ { "id" => visit.id, "form" => "instance", "cancelled" => true } ] })
    rescue Notifier::QuotaReached
      nil
    end
  end
end
