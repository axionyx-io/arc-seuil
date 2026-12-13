# frozen_string_literal: true

module App
  # « Approbations » (VIS-16) : visites en attente dont l'utilisateur est approbateur (responsable de l'hôte dans
  # l'annuaire, ou visits.approve), avec hôte, date, site, type et nombre de visiteurs (pas de nom : l'approbation porte
  # sur la visite). Approuver envoie les invitations ; refuser annule et prévient l'hôte. Chaque visite est revérifiée.
  class ApprovalsController < BaseController
    skip_after_action :verify_authorized # autorisation par visite : VisitApproval.approver? (responsable ou permission)

    # Décision déjà prise par un autre approbateur (ou double clic) : 409 nommé, aucun effet (revue 30e52b7, MEDIUM).
    rescue_from VisitApproval::AlreadyDecided do
      render json: { error: "already_decided" }, status: :conflict
    end

    def index
      render json: { approvals: VisitApproval.pending_for(current_user).map { |visit| approval_json(visit) } }
    end

    def approve
      visit = pending_visit
      announced = VisitApproval.announced?(visit) # VIS-08 : déjà annoncée → « Visite modifiée », pas une invitation neuve
      visit = VisitApproval.approve!(visit, current_user)
      invited = begin
        VisitInvitations.deliver_after_approval!(visit, announced: announced).size
      rescue Notifier::QuotaReached
        0
      end
      IntranetAnnouncements.changed!(visit)
      render json: { visit: approval_json(visit), invitations: invited }
    end

    def refuse
      visit = VisitApproval.refuse!(pending_visit, current_user)
      IntranetAnnouncements.changed!(visit)
      render json: { visit: approval_json(visit) }
    end

    private

    # Visite dont l'utilisateur est approbateur ; sinon « introuvable », sans dire si elle existe. Le statut est jugé sous
    # le verrou par VisitApproval.decide! : déjà décidée → 409 nommé (pour l'approbateur seulement).
    def pending_visit
      visit = Visit.find_by(public_id: params[:id].to_s)
      raise ActiveRecord::RecordNotFound unless visit && VisitApproval.approver?(current_user, visit)

      visit
    end

    def approval_json(visit)
      { public_id: visit.public_id, status: visit.status, scheduled_at: visit.scheduled_at.iso8601, duration_min: visit.duration_min,
        site: visit.site.name, time_zone: visit.site.time_zone, host: visit.host_user.name, visitor_type: visit.visitor_type.name,
        visitors: visit.visit_visitors.count, purpose: visit.purpose, series: visit.recurrence.present? }
    end
  end
end
