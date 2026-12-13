# frozen_string_literal: true

# Invitations de réunion reçues sur la boîte dédiée (INT-11, VIS-15) → propositions de visite pour leur organisateur.
# 1. lecture (InvitationParser) ; message illisible, sans calendrier ou trop gros : écarté ;
# 2. routage (CrossTenant::InvitationMailbox) : organisateur = expéditeur, collaborateur connu qui pré-annonce dans
#    l'entité ; sinon rejet SANS RÉPONSE, journalisé sans adresse ;
# 3. sous la portée de l'entité : un même message n'est lu qu'une fois (empreinte du Message-ID) ; une nouvelle version
#    de la même réunion (UID, SEQUENCE plus grande ou égale) remplace la proposition encore en attente ; une annulation
#    d'une réunion jamais confirmée retire ses propositions ; sinon, proposition « à confirmer » rattachée à la visite
#    déjà créée pour cette réunion. Participants retenus : les personnes externes (ni l'organisateur, ni un
#    collaborateur connu, ni la boîte elle-même).
module InboundInvitations
  module_function

  def ingest!(raw, mailbox_address:, now: Time.current)
    parsed = InvitationParser.parse(raw)
    route = CrossTenant::InvitationMailbox.route(parsed, mailbox_address: mailbox_address)
    return rejected("unknown_organizer") if route.nil?

    ActsAsTenant.with_tenant(route.tenant) { record!(parsed, route.user, mailbox_address, now) }
  rescue InvitationParser::Invalid => e
    rejected(e.message.split.first)
  end

  def record!(parsed, user, mailbox_address, now)
    message = InboundInvitation.digest(parsed.message_id.presence || Digest::SHA256.hexdigest(parsed.uid + parsed.sequence.to_s))
    return :duplicate if InboundInvitation.exists?(message_digest: message)

    uid = InboundInvitation.digest(parsed.uid)
    previous = InboundInvitation.where(ical_uid_digest: uid, host_user_id: user.id)
    return :outdated if previous.where("sequence > ?", parsed.sequence).exists?

    # Une version non authentifiée ne remplace jamais une proposition authentifiée : les deux restent, l'hôte choisit
    # (revue d563ba9, LOW).
    replaced = parsed.authenticated ? previous.pending : previous.pending.where(sender_authenticated: false)
    replaced.update_all(status: "superseded", decided_at: now, updated_at: now) # rubocop:disable Rails/SkipsModelValidations
    visit = previous.where.not(visit_id: nil).order(:id).last&.visit
    if parsed.method == "CANCEL" && visit.nil?
      Seuil::Audit.record("invitation.received", actor: "mailbox", after: { "kind" => "cancel", "outcome" => "withdrawn" })
      return :withdrawn
    end

    invitation = InboundInvitation.create!(
      host_user: user, visit: visit, kind: parsed.method == "CANCEL" ? "cancel" : "request", ical_uid_digest: uid, sequence: parsed.sequence,
      message_digest: message, starts_at: parsed.starts_at, duration_min: parsed.duration_min, subject: parsed.subject, location: parsed.location,
      attendees: external(parsed, mailbox_address), sender_authenticated: parsed.authenticated, received_at: now
    )
    Seuil::Audit.record("invitation.received", actor: "mailbox", subject: invitation,
                                               after: { "kind" => invitation.kind, "authenticated" => invitation.sender_authenticated,
                                                        "visitors" => invitation.attendees.size, "update" => visit.present? })
    invitation
  end

  def external(parsed, mailbox_address)
    own = mailbox_address.to_s.downcase.split("@", 2)
    internal = User.where(email: parsed.attendees.map { |a| a["email"] }).pluck(:email)
    parsed.attendees.reject do |attendee|
      email = attendee["email"]
      local, domain = email.split("@", 2)
      email == parsed.organizer || internal.include?(email) || (domain == own.last && local.split("+").first == own.first)
    end.uniq { |a| a["email"] }
  end

  def rejected(reason)
    Rails.logger.info({ event: "invitation.rejected", reason: reason }.to_json) # jamais l'adresse ni l'objet
    :"rejected_#{reason}"
  end
end
