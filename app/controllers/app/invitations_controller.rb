# frozen_string_literal: true

module App
  # Invitations Outlook à confirmer (INT-11, VIS-15) : propositions reçues par la boîte dédiée, visibles de leur seul
  # organisateur (l'hôte), jamais d'un collègue ni de la réception. La confirmation passe par les écrans de visite
  # habituels (création préremplie, modification ou annulation), qui portent le paramètre `invitation` ; ici : liste,
  # détail pour préremplir, et « écarter ».
  class InvitationsController < BaseController
    before_action { authorize Visit, :create_any_or_own? }

    def index
      invitations = own.pending.includes(:visit).order(:received_at).limit(50)
      render json: { invitations: invitations.map { |i| invitation_json(i) } }
    end

    def show
      render json: { invitation: invitation_json(own.pending.find_by_public_id!(params[:id])) }
    end

    def dismiss
      invitation = own.pending.find_by_public_id!(params[:id])
      invitation.update!(status: "dismissed", decided_at: Time.current)
      Seuil::Audit.record("invitation.dismissed", subject: invitation, after: { "kind" => invitation.kind })
      head :no_content
    end

    private

    def own = InboundInvitation.where(host_user: current_user)

    # `time_zone` : fuseau dans lequel afficher l'heure proposée (VIS-15 ; audit de recette du 17/11 :
    # 09:00 au lieu de 10:00 dans un navigateur en UTC) : celui du site de la visite liée, sinon celui du site où la
    # visite sera créée par défaut (site par défaut de l'entité, que l'écran de création présélectionne).
    def invitation_json(invitation)
      visit = invitation.visit
      zone = visit&.site&.time_zone || default_site(current_tenant.sites.order(:name).to_a)&.time_zone
      { id: invitation.public_id, kind: invitation.kind, starts_at: invitation.starts_at&.iso8601, duration_min: invitation.duration_min,
        time_zone: zone,
        subject: invitation.subject, location: invitation.location, authenticated: invitation.sender_authenticated,
        received_at: invitation.received_at.iso8601,
        visitors: Array(invitation.attendees).map { |a| { name: a["name"], email: a["email"] } },
        visit: visit && { public_id: visit.public_id, scheduled_at: visit.scheduled_at.iso8601, status: visit.status,
                          time_zone: visit.site.time_zone } }
    end
  end
end
