# frozen_string_literal: true

# Approbation d'une visite avant l'envoi de l'invitation (VIS-16), sous la portée de l'entité :
# - un type de visiteur peut l'exiger (visitor_types.requires_approval) ; la visite naît alors « pending_approval » :
#   aucune invitation ne part, le kiosque et le poste d'accueil ne l'attendent pas (ils ne lisent que « expected ») ;
# - approbateurs : le responsable de l'hôte dans l'annuaire (users.manager, INT-01), s'il est actif et membre de
#   l'entité, et toute personne qui détient visits.approve dans l'entité ; JAMAIS l'hôte ni l'auteur de la demande
#   (created_by : quatre yeux, G5 Axionyx du 14/11 11h29, même s'il change l'hôte ensuite) ;
# - les approbateurs sont prévenus par e-mail (sans nom de visiteur) ; l'approbation passe la visite (et sa série) en
#   « expected » et envoie les invitations ; le refus l'annule et prévient l'hôte ; tout est journalisé ;
# - une seule décision gagne (verrou de ligne, revue 30e52b7 MEDIUM) : la seconde reçoit AlreadyDecided (409), et seuls
#   les effets de la décision gagnante partent (invitations, e-mail de refus, journal) ;
# - une visite approuvée dont la date ou l'hôte change repasse en attente : rien ne part avant la nouvelle décision.
module VisitApproval
  STATUS = "pending_approval"

  class AlreadyDecided < StandardError; end
  # Visite à approuver sans aucun approbateur possible (revue cdc_baf3297, MEDIUM ; Axionyx 13h03) : jamais une attente
  # muette, la création ou la modification est refusée (422 nommé).
  class NoApprover < StandardError
    attr_reader :visitor_type_key

    def initialize(visitor_type_key = nil)
      @visitor_type_key = visitor_type_key
      super("aucun approbateur")
    end
  end

  module_function

  def required?(visit) = visit.visitor_type.requires_approval

  # Approbateurs par requête bornée (secu 30e52b7, LOW 4) : détenteurs de visits.approve dans l'entité, plus le
  # responsable de l'hôte s'il est membre ; sans l'hôte ni l'auteur de la demande.
  def approvers(visit) = approvers_for(host: visit.host_user, creator: visit.created_by)

  # Même règle sans visite (choix du type) : aucune visite fictive construite (visit_announced_spec : toute
  # construction de visite est un chemin de création ; fusion du lot C).
  def approvers_for(host:, creator:)
    holders = RoleAssignment.joins(:role).where("JSON_CONTAINS(roles.permissions, ?)", Seuil::Permissions::VISITS_APPROVE.to_json)
                            .pluck(:user_id)
    manager = host&.manager_id
    ids = holders + (manager && RoleAssignment.exists?(user_id: manager) ? [ manager ] : [])
    User.active.where(id: ids.uniq).where.not(id: [ host&.id, creator&.id ].compact).order(:id).to_a
  end

  # Au moins un approbateur de la visite a une adresse e-mail : sinon personne n'est prévenu, et l'écran le dit
  # (le demandeur à l'enregistrement, la barre du haut des approbateurs).
  def reachable?(visit) = approvers(visit).any? { |approver| approver.email.present? }

  # Avant même de connaître la visite (choix du type, fiche du type) : un détenteur actif de visits.approve a une adresse,
  # ou, pour un hôte donné, son responsable (membre de l'entité) en a une.
  def reachable_for?(host: nil, creator: nil)
    approvers_for(host: host, creator: creator).any? { |approver| approver.email.present? }
  end

  # Rôle qui porte visits.approve sans AUCUN membre joignable (compte actif avec adresse) : l'écran Rôles le dit.
  # Un rôle sans le droit d'approuver n'est jamais concerné.
  def unreachable_role?(role)
    return false unless role.permissions.to_a.include?(Seuil::Permissions::VISITS_APPROVE)

    !RoleAssignment.where(role_id: role.id).joins(:user).merge(User.active).where.not(users: { email: [ nil, "" ] }).exists?
  end

  def approver?(user, visit)
    return false if user.nil? || [ visit.host_user_id, visit.created_by_id ].include?(user.id)

    approvers(visit).any? { |approver| approver.id == user.id }
  end

  # Approbateur d'au moins une visite possible dans l'entité : menu « Approbations » (le serveur revérifie chaque visite).
  def approver_somewhere?(context)
    context.can?(Seuil::Permissions::VISITS_APPROVE) || User.where(manager_id: context.user.id).where(id: RoleAssignment.select(:user_id)).exists?
  end

  # Visites en attente que l'utilisateur peut décider : toutes s'il détient visits.approve, sinon celles des hôtes dont il
  # est le responsable ; jamais les siennes (hôte ou auteur). Une requête, pas une boucle sur les utilisateurs.
  def pending_for(user)
    return Visit.none unless RoleAssignment.exists?(user_id: user.id) && user.active

    scope = Visit.where(status: STATUS, recurrence_parent_id: nil).where.not(host_user_id: user.id)
                 .where("visits.created_by_id IS NULL OR visits.created_by_id <> ?", user.id)
    unless AuthContext.new(user, ActsAsTenant.current_tenant).can?(Seuil::Permissions::VISITS_APPROVE)
      scope = scope.where(host_user_id: User.where(manager_id: user.id).select(:id))
    end
    scope.includes(:host_user, :site, :visitor_type).order(:scheduled_at).to_a
  end

  # À la création (VisitsController) : en attente si le type l'exige ; l'auteur n'approuve jamais sa propre demande.
  def on_create!(visit, _actor)
    return false unless required?(visit)

    request!(visit)
    true
  end

  # Refus si une visite qui exige une approbation n'a aucun approbateur (création, changement d'hôte, remise en attente).
  def ensure_approvers!(visit)
    return unless required?(visit) && approvers(visit).empty?

    # Journalisé par l'appelant, HORS de la transaction annulée (revue 1c98c1f, LOW).
    raise NoApprover, visit.visitor_type.key
  end

  # Visite approuvée dont la date ou l'hôte vient de changer (VisitsController#update) : de nouveau en attente, sans
  # e-mail aux visiteurs ; avant = { id => [scheduled_at, host_user_id] } relevé avant la modification.
  def reopen_changed!(visits, before)
    reopened = visits.select do |visit|
      visit.reload
      required?(visit) && visit.status == "expected" && before[visit.id] && before[visit.id] != [ visit.scheduled_at, visit.host_user_id ]
    end
    # Visite encore en attente dont l'hôte a changé : elle doit garder au moins un approbateur.
    visits.each { |visit| ensure_approvers!(visit) if visit.status == STATUS && !reopened.include?(visit) }
    return [] if reopened.empty?

    reopened.each { |visit| ensure_approvers!(visit) }

    Visit.where(id: reopened.map(&:id)).update_all(status: STATUS, approved_by_id: nil, approval_decided_at: nil, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    reopened.each { |visit| request!(visit.reload, reopened: true) }
    reopened
  end

  # Visite déjà annoncée au visiteur (invitation, modification ou avis « à confirmer » mis en file ou parti), pour elle ou
  # sa série (VIS-08 × VIS-16, Axionyx 28/11 20h06) : à la remise en attente il est prévenu, à la ré-approbation il reçoit
  # « Visite modifiée » et non une invitation neuve.
  ANNOUNCING = %w[visitor_mailer.invitation visitor_mailer.updated visitor_mailer.pending_change].freeze

  def announced?(visit)
    Notification.where(visit_id: [ visit.id, visit.recurrence_parent_id ].compact, channel: "email", template: ANNOUNCING)
                .where.not(status: "failed").exists?
  end

  def snapshot(visit)
    series(visit).pluck(:id, :scheduled_at, :host_user_id).to_h { |id, at, host| [ id, [ at, host ] ] }
  end

  def request!(visit, reopened: false)
    series(visit).where(status: "expected").update_all(status: STATUS) unless reopened # rubocop:disable Rails/SkipsModelValidations
    people = approvers(visit)
    Seuil::Audit.record("visit.approval_requested", subject: visit, after: { "approvers" => people.size, "reopened" => reopened })
    # Un approbateur sans adresse (compte de secours local) n'est pas prévenu par e-mail : il voit la visite dans
    # Approbations ; aucun envoi voué à l'échec (relecture d'Axionyx du 28/11 sur la démo).
    people.select { |approver| approver.email.present? }.each do |approver|
      Notifier.email(mailer: "HostMailer", action: "approval_requested", to: approver.email, locale: visit.tenant.default_locale, visit: visit,
                     params: { visit: visit })
    end
  end

  def approve!(visit, actor)
    decide!(visit, actor, "expected")
    Seuil::Audit.record("visit.approved", subject: visit, after: { "by_creator" => false })
    notify_approved!(visit, actor)
    visit
  end

  # Le demandeur (et l'hôte s'il n'est pas le demandeur) apprend l'approbation (audit neutre du 26/11 : « le demandeur
  # n'est pas prévenu »). Quota atteint : l'approbation reste faite.
  def notify_approved!(visit, actor)
    [ visit.created_by, visit.host_user ].compact.uniq.reject { |user| user.id == actor.id || user.email.blank? }.each do |user|
      Notifier.email(mailer: "HostMailer", action: "visit_approved", to: user.email, locale: visit.tenant.default_locale, visit: visit,
                     params: { visit: visit })
    end
  rescue Notifier::QuotaReached
    nil
  end

  def refuse!(visit, actor)
    decide!(visit, actor, "cancelled")
    Seuil::Audit.record("visit.refused", subject: visit)
    Notifier.email(mailer: "HostMailer", action: "visit_refused", to: visit.host_user.email, locale: visit.tenant.default_locale, visit: visit,
                   params: { visit: visit })
    visit
  end

  # Transition atomique : la ligne de la visite est verrouillée, son statut relu sous le verrou ; une seule décision
  # gagne, l'autre lève AlreadyDecided (aucun effet). Les effets partent après, chez l'appelant de la décision gagnante.
  def decide!(visit, actor, status)
    raise ActiveRecord::RecordNotFound unless approver?(actor, visit)

    Visit.transaction do
      visit.lock!
      raise AlreadyDecided unless visit.status == STATUS

      now = Time.current
      count = series(visit).where(status: STATUS).update_all(status: status, approved_by_id: actor.id, approval_decided_at: now, # rubocop:disable Rails/SkipsModelValidations
                                                             cancelled_at: status == "cancelled" ? now : nil, updated_at: now)
      raise AlreadyDecided if count.zero?
    end
    visit.reload
  end

  def series(visit)
    Visit.where(id: visit.id).or(Visit.where(recurrence_parent_id: visit.id))
  end
end
