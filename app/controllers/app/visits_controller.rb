# frozen_string_literal: true

module App
  # Visites (VIS-01, VIS-02, VIS-09) : « Mes visites » de l'hôte ou registre de la réception (à venir, en cours,
  # passées, 20 par page), pré-enregistrement pour tout hôte (visits.create_any) ou pour soi (visits.create_own).
  class VisitsController < BaseController
    PER_PAGE = 20
    MAX_PAGE = 500
    TABS = %w[upcoming current past].freeze

    after_action :verify_policy_scoped, only: :index

    def index
      authorize Visit
      scope = filtered(policy_scope(Visit))
      page = params[:page].to_i.clamp(1, MAX_PAGE)
      visits = scope.includes(:site, :host_user, :visitor_type, visit_visitors: :visitor).offset((page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
      render json: { visits: visits.first(PER_PAGE).map { |v| visit_json(v) }, page: page, more: visits.size > PER_PAGE, per_page: PER_PAGE }
    end

    def show
      visit = policy_scope(Visit).find_by_public_id!(params[:id])
      authorize visit
      render json: { visit: visit_json(visit, detail: true) }
    end

    # Document déposé par un visiteur avant sa visite (VIS-13) : à qui voit la visite (réception, hôte de la visite) ;
    # chaque téléchargement est journalisé ; jamais mis en cache.
    def document
      visit = policy_scope(Visit).find_by_public_id!(params[:id])
      authorize visit, :show?
      document = VisitorDocument.joins(:visit_visitor).where(visit_visitors: { visit_id: visit.id }).find_by_public_id!(params[:document_id])
      raise ActiveRecord::RecordNotFound unless document.file.attached?

      Seuil::Audit.record("visitor_document.downloaded", subject: visit, after: { "request" => document.request_key })
      response.headers["Cache-Control"] = "no-store"
      response.headers["X-Content-Type-Options"] = "nosniff"
      send_data document.file.download, filename: document.file.filename.to_s, type: document.file.content_type, disposition: "attachment"
    end

    # Données du formulaire : sites et types de l'entité, hôte imposé ou au choix (VIS-02).
    def new
      authorize Visit, :create_any_or_own?
      sites = current_tenant.sites.includes(:site_tenants).order(:name)
      render json: {
        sites: sites.map { |s| { public_id: s.public_id, name: s.name, time_zone: s.time_zone, default: s.site_tenant_for(current_tenant).site_settings.default_site } },
        visitor_types: VisitorType.active.ordered.map do |t|
          { public_id: t.public_id, name: t.name, group_visit: t.group_visit, announce_default: t.announce_default, requires_approval: t.requires_approval }
        end,
        # VIS-16 : un type à approuver choisi alors qu'aucun approbateur de cet hôte n'a d'adresse.
        approvers_reachable: VisitApproval.reachable_for?(host: current_user, creator: current_user),
        # Installation neuve (constat c) : sans type, le formulaire le dit ; le lien vers l'écran
        # des types n'est montré qu'à qui peut les gérer (même règle que l'écran, VisitorTypePolicy).
        visitor_types_manageable: policy(VisitorType).index?,
        host_choice: pundit_user.can?(Seuil::Permissions::VISITS_CREATE_ANY),
        # ADM-13 : langues proposées pour chaque visiteur ; défaut quand le contact n'en a pas mémorisé.
        locales: current_tenant.locales, default_locale: current_tenant.default_locale,
        me: { login: current_user.login, name: current_user.name },
        # Assistant (NOT-05) : hôtes pour qui il peut aussi préparer une visite.
        delegators: User.where(id: pundit_user.delegator_ids).order(:name).map { |u| { login: u.login, name: u.name } },
        # Jour passé (relecture2 08/12 15h16) : le formulaire compare le jour choisi à l'heure du serveur, jamais à celle du poste.
        server_time: Time.current.utc.iso8601(3)
      }
    end

    def create
      authorize Visit, :create_any_or_own?
      if unconfirmed_guests.any?
        message = t("app.visits.confirm_guests")
        return render json: { error: "invalid", fields: { "visitors" => message }, details: [ message ] }, status: :unprocessable_content
      end
      # Autorisation sur la visite préparée (hôte connu), AVANT toute écriture (relecture b14).
      booking = VisitBooking.new(actor: current_user, context: pundit_user, attributes: visit_params, visitors: visitors_params,
                                 recurrence: recurrence_params).prepare!
      authorize booking.visit, :create?
      VisitApproval.ensure_approvers!(booking.visit) # VIS-16 : jamais une attente muette, avant toute écriture
      booking.save!
      IntranetAnnouncements.changed!(booking.visit)
      WatchlistCheckJob.perform_later(booking.visit) # SEC-02 : contrôle discret, en job
      booking.visit.update!(invitation_locale: invitation_locale) if booking.visit.invitation_locale.blank?
      # VIS-16 : visite à approuver → aucune invitation avant l'approbation (les approbateurs sont prévenus).
      pending = VisitApproval.on_create!(booking.visit, current_user)
      invited = pending ? false : deliver_invitations(booking.visit)
      settle_invitation!(booking.visit, "confirmed") # INT-11 : proposition Outlook confirmée par cette création
      render json: { visit: visit_json(booking.visit.reload, detail: true), invitations_queued: invited, approval_pending: pending,
                     scheduled_in_past: scheduled_in_past?(series_of(booking.visit)), **approval_reach(pending ? [ booking.visit ] : []) }, status: :created
    rescue VisitBooking::Invalid => e
      render json: { error: "invalid", fields: e.errors, details: e.errors.values }, status: :unprocessable_content
    rescue VisitApproval::NoApprover => e
      Seuil::Audit.record("visit.no_approver", after: { "visitor_type" => e.visitor_type_key }) # hors transaction
      message = t("app.visits.no_approver")
      render json: { error: "no_approver", fields: { "visitor_type" => message }, details: [ message ] }, status: :unprocessable_content
    end

    # Modification (VIS-08) : cette occurrence ou la suite de la série ; e-mail de mise à jour aux visiteurs.
    def update
      visit = policy_scope(Visit).find_by_public_id!(params[:id])
      authorize visit
      before = VisitApproval.snapshot(visit)
      change = nil
      languages_changed = 0
      reopened = []
      # VIS-16 : modification et remise en attente d'un bloc ; aucun approbateur possible → tout est annulé (422).
      ActiveRecord::Base.transaction do
        # ADM-13 : langue de chaque visiteur, gardée avant les envois de la modification (annulée avec elle).
        languages_changed = change_locales!(visit)
        change = VisitChange.new(visit: visit, actor: current_user, context: pundit_user, scope: params[:scope])
                            .update!(params.expect(visit: %i[scheduled_at duration_min purpose host]))
        # G5 Axionyx du 14/11 11h29 : visite approuvée dont la date ou l'hôte change → de nouveau en attente.
        reopened = VisitApproval.reopen_changed!(change.changed, before)
        # INT-11 : la proposition Outlook n'est réglée que si la modification tient (annulée avec elle sinon).
        settle_invitation!(visit, "applied")
      end
      # Un e-mail seulement si quelque chose a réellement changé (relecture b19).
      # Visite à approuver (VIS-16) : les visiteurs ne reçoivent rien avant la décision.
      # VIS-08 × VIS-16 : déjà annoncée au visiteur et de nouveau à approuver → il apprend tout de
      # suite que l'heure annoncée ne vaut plus et qu'une confirmation suit ; jamais annoncée → rien avant la décision.
      notified = if change.changed.none? then false
      elsif visit.reload.status != VisitApproval::STATUS then notify_visitors(visit, "updated", change)
      elsif VisitApproval.announced?(visit) then notify_visitors(visit, "pending_change", change, previous_at: change.original_at&.utc&.iso8601)
      else false
      end
      change.changed.each { |changed| IntranetAnnouncements.changed!(changed) }
      change.changed.each { |changed| Webhooks.emit!("visit.updated", changed) } # INT-08
      render json: { visit: visit_json(visit, detail: true), changed: change.changed.size, notified: notified, languages_changed: languages_changed,
                     scheduled_in_past: day_moved?(visit, change.original_at) && scheduled_in_past?(change.changed),
                     **approval_reach(reopened) }
    rescue VisitBooking::Invalid => e
      render json: { error: "invalid", fields: e.errors, details: e.errors.values }, status: :unprocessable_content
    rescue VisitApproval::NoApprover => e
      Seuil::Audit.record("visit.no_approver", after: { "visitor_type" => e.visitor_type_key }) # hors transaction
      message = t("app.visits.no_approver")
      render json: { error: "no_approver", fields: { "visitor_type" => message }, details: [ message ] }, status: :unprocessable_content
    end

    # Annulation (VIS-08) : cette occurrence ou la suite de la série ; e-mail d'annulation (.ics).
    def destroy
      visit = policy_scope(Visit).find_by_public_id!(params[:id])
      authorize visit
      was_pending = visit.status == VisitApproval::STATUS # VIS-16 : jamais invitée, donc pas d'annulation aux visiteurs
      change = VisitChange.new(visit: visit, actor: current_user, context: pundit_user, scope: params[:scope]).cancel!
      notified = was_pending ? false : notify_visitors(visit.reload, "cancelled", change)
      change.changed.each { |changed| IntranetAnnouncements.changed!(changed) }
      change.changed.each { |changed| Webhooks.emit!(changed.status == "cancelled" ? "visit.cancelled" : "visit.updated", changed) } # INT-08
      settle_invitation!(visit, "applied") # INT-11 : annulation Outlook appliquée
      render json: { visit: visit_json(visit, detail: true), cancelled: change.changed.size, notified: notified }
    rescue VisitBooking::Invalid => e
      render json: { error: "invalid", fields: e.errors, details: e.errors.values }, status: :unprocessable_content
    end

    # Import d'une liste de visiteurs (VIS-07) : rien n'est enregistré, les lignes valables préremplissent le
    # formulaire ; le rapport cite les lignes refusées et leurs motifs, jamais les valeurs (plan §4.5).
    def import
      authorize Visit, :create_any_or_own?
      result = VisitorImport.new(params[:file]).call
      if result.fatal
        render json: { error: "invalid", details: [ result.fatal ] }, status: :unprocessable_content
      else
        render json: { visitors: result.rows, errors: result.errors }
      end
    end

    def import_template
      authorize Visit, :create_any_or_own?
      send_data VisitorImport.template_csv, filename: "visiteurs.csv", type: "text/csv; charset=utf-8"
    end

    # Renvoi de l'invitation aux visiteurs qui ont une adresse (NOT-02) : seulement pour une visite encore attendue
    # et dont la fin + 24 h n'est pas passée ; débit limité par utilisateur et par visite (Rack::Attack).
    def invitation
      visit = policy_scope(Visit).find_by_public_id!(params[:id])
      authorize visit, :update?
      if visit.status != "expected" || visit.ends_at + 24.hours < Time.current
        return render json: { error: "invalid", details: [ t("app.visits.invitation_closed") ] }, status: :unprocessable_content
      end

      sent = send_invitations(visit)
      render json: { sent: sent.size }
    rescue Notifier::QuotaReached
      render json: { error: "too_many_requests", details: [ t("app.visits.invitation_quota") ] }, status: :too_many_requests
    end

    # Lien du visiteur depuis la fiche (VIS-05, VIS-08, VIS-13, NOT-07, SECU-09, ordre d'Axionyx du
    # 28/11 et décision d'Axionyx du 28/11, lot C) : pour copier ou ouvrir le lien qu'un visiteur n'a pas sous la main.
    # Mêmes droits et mêmes bornes que le renvoi de l'invitation (modifier la visite : son hôte, son assistant ou la
    # réception ; visite encore attendue, fin + 24 h non passée) ; participation non annulée de CETTE visite ; finalité
    # qui s'applique (VisitorLinks).
    # - « Copier » / « Ouvrir » (mode copy | open) REDONNENT le lien en cours encore valable (celui de l'e-mail compris) :
    #   rien n'est révoqué. S'il n'y en a aucun, un premier lien est créé. Un lien en cours émis avant que les jetons
    #   soient gardés ne peut pas être redonné : 409, l'écran propose « Nouveau lien ».
    # - « Nouveau lien » (renew) : nouveau jeton, le précédent de même finalité révoqué (visit_link.issued).
    # Chaque copie ou ouverture est journalisée (visit_link.shown : finalité, geste, canal ; jamais le jeton) ; réponse
    # jamais mise en cache ; débit limité.
    def visitor_link
      visit = policy_scope(Visit).find_by_public_id!(params[:id])
      authorize visit, :update?
      participation = visit.visit_visitors.where.not(status: "cancelled").find_by_public_id!(params[:participation].to_s)
      if visit.status != "expected" || visit.ends_at + 24.hours < Time.current
        return render json: { error: "invalid", details: [ t("app.visits.visitor_link_closed") ] }, status: :unprocessable_content
      end

      purpose = params[:purpose].to_s
      visitor = participation.visitor
      unless VisitorLinks.applicable?(visit, visitor, purpose)
        return render json: { error: "invalid", details: [ t("app.visits.visitor_link_unavailable") ] }, status: :unprocessable_content
      end

      renew = ActiveModel::Type::Boolean.new.cast(params[:renew]) == true
      link = VisitLink.reusable(visit, visitor, purpose) unless renew
      token = link&.url_token
      reused = link.present?
      if link.nil?
        if !renew && VisitLink.live(visit, visitor, purpose).exists?
          return render json: { error: "not_recoverable", details: [ t("app.visits.visitor_link_not_recoverable") ] }, status: :conflict
        end

        link, token = VisitorLinks.issue!(visit, visitor, purpose, channel: "back_office")
      end
      mode = params[:mode].to_s == "open" ? "open" : "copy"
      Seuil::Audit.record("visit_link.shown", subject: link, after: { "purpose" => purpose, "mode" => mode, "channel" => "back_office" })

      response.headers["Cache-Control"] = "no-store"
      render json: { url: guest_link_url(token, locale: participation.visitor_locale), # ADM-13
                     purpose: link.purpose, expires_at: link.expires_at.in_time_zone(visit.site.zone).iso8601, uses: link.uses_left,
                     reused: reused, renewed: renew }
    end

    private

    # ADM-13 : langue choisie pour chaque participation de CETTE visite (identifiant public → fr|de|en), mémorisée aussi
    # sur le contact du carnet ; une participation d'une autre visite ou une langue inconnue est ignorée.
    def change_locales!(visit)
      wanted = params[:locales]
      return 0 unless wanted.is_a?(ActionController::Parameters)

      visit.visit_visitors.includes(:visitor).count do |vv|
        locale = VisitVisitor.supported_locale(wanted[vv.public_id])
        next false if locale.nil? || vv.locale == locale

        vv.update!(locale: locale)
        vv.visitor.remember_locale!(locale)
        true
      end
    end

    # Visite datée d'un JOUR passé dans le fuseau de son site (relecture2 08/12 15h16 : acceptée sans rien dire). Acceptée
    # (trace d'une venue), mais dite à l'écran, à la création comme à la modification ; une heure passée AUJOURD'HUI n'est
    # pas signalée (limite volontaire, Axionyx 08:42Z : visiteur déjà arrivé ou en retard, geste normal de l'accueil).
    # Série (tm-m3) : la date la PLUS ANCIENNE des visites créées ou déplacées. Les visites d'une même création ou d'un
    # même déplacement sont sur le même site.
    def scheduled_in_past?(visits)
      earliest = Array(visits).min_by(&:scheduled_at)
      return false unless earliest

      zone = earliest.site.zone
      earliest.scheduled_at.in_time_zone(zone).to_date < Time.current.in_time_zone(zone).to_date
    end

    # Toutes les visites d'une création : la visite et, pour une série, ses occurrences.
    def series_of(visit) = [ visit, *Visit.where(recurrence_parent_id: visit.id) ]

    # Une modification qui ne change pas le JOUR (visite déjà passée dont on corrige le motif ou l'heure) n'avertit pas.
    def day_moved?(visit, original_at)
      return false unless original_at

      zone = visit.site.zone
      original_at.in_time_zone(zone).to_date != visit.scheduled_at.in_time_zone(zone).to_date
    end

    # VIS-16 : visite mise en attente sans aucun approbateur joignable par e-mail → le demandeur
    # lit qu'il doit prévenir un approbateur lui-même (la visite attend dans « Approbations »).
    def approval_reach(pending_visits)
      unreachable = pending_visits.any? { |visit| !VisitApproval.reachable?(visit) }
      unreachable ? { approval_unreachable: true, approval_notice: t("app.visits.approval_unreachable") } : { approval_unreachable: false }
    end

    # Proposition Outlook (INT-11) réglée par l'action de l'hôte : seulement l'une des SIENNES, encore en attente, et
    # pour une création ou pour la visite qu'elle vise ; jamais celle d'un autre (paramètre ignoré sinon).
    # INT-11 (revue sécurité 5d3c081, rendue bloquante) : un invité repris d'une proposition Outlook NON authentifiée doit
    # avoir été ajouté explicitement par l'hôte (confirmed_guests) ; rien n'est prérempli pour une telle proposition.
    # confirmed_guests est DÉCLARÉ par le navigateur de l'hôte connecté : c'est une garde contre le préremplissage et la
    # validation sans lecture, pas une barrière contre l'hôte lui-même (qui peut toujours saisir ses invités).
    def unconfirmed_guests
      return [] if params[:invitation].blank?

      invitation = InboundInvitation.pending.find_by(public_id: params[:invitation].to_s, host_user: current_user)
      return [] if invitation.nil? || invitation.sender_authenticated

      proposed = Array(invitation.attendees).filter_map { |a| a["email"].to_s.strip.downcase.presence }
      confirmed = Array(params[:confirmed_guests]).map { |email| email.to_s.strip.downcase }
      typed = visitors_params.filter_map { |v| v["email"].to_s.strip.downcase.presence }
      (typed & proposed) - confirmed
    end

    def settle_invitation!(visit, status)
      return if params[:invitation].blank?

      invitation = InboundInvitation.pending.find_by(public_id: params[:invitation].to_s, host_user: current_user)
      return if invitation.nil? || (status == "applied" && invitation.visit_id != visit.id) || (status == "confirmed" && invitation.visit_id)

      invitation.update!(status: status, visit: visit, decided_at: Time.current)
      Seuil::Audit.record("invitation.confirmed", subject: invitation, after: { "kind" => invitation.kind, "visit" => visit.public_id })
    end

    # Une notification par participation encore attendue ayant une adresse (relecture b19), avec les événements .ics
    # de la modification ; quota quotidien commun (Notifier). Retourne false si rien n'a pu partir. La modification
    # est enregistrée quoi qu'il arrive : un échec d'envoi est signalé dans la réponse (notified: false).
    def notify_visitors(visit, action, change, **extra)
      calendar = change.calendar.map { |entry| { "id" => entry.visit.id, "form" => entry.form.to_s, "cancelled" => entry.cancelled } }
      recipients = change.recipients.select { |vv| vv.visitor.email.present? }
      Notifier.ensure_quota!(recipients.size) # tout ou rien : jamais une moitié des visiteurs prévenue
      recipients.each do |vv|
        Notifier.email(mailer: "VisitorMailer", action: action, to: vv.visitor.email, locale: vv.visitor_locale, visit: visit, # ADM-13
                       params: { visit_visitor: vv, calendar: calendar, **extra })
      end
      true
    rescue StandardError => e
      Rails.logger.error({ event: "visit.notification_failed", visit: visit.public_id, error: e.class.name }.to_json)
      false
    end

    # Après l'enregistrement de la visite : un échec de mise en file n'annule pas la visite créée, il est signalé
    # dans la réponse (201, invitations_queued: false) et journalisé (relecture b15).
    def deliver_invitations(visit)
      send_invitations(visit)
      true
    rescue StandardError => e
      Rails.logger.error({ event: "visit.invitations_failed", visit: visit.public_id, error: e.class.name }.to_json)
      false
    end

    # VIS-03, NOT-02 : une invitation par visiteur ayant une adresse, dans la langue choisie pour lui (ADM-13).
    def send_invitations(visit)
      VisitInvitations.deliver!(visit) # ADM-13 : chacun dans la langue de sa participation
    end

    def invitation_locale
      Tenant::SUPPORTED_LOCALES.include?(params.dig(:visit, :locale).to_s) ? params.dig(:visit, :locale).to_s : current_tenant.default_locale
    end

    def visit_params
      params.expect(visit: %i[site visitor_type host scheduled_at duration_min purpose participants_count locale announce announcement_title announcement_audience])
    end

    def recurrence_params
      params[:recurrence].is_a?(ActionController::Parameters) ? params[:recurrence].permit(:freq, :interval, :until, :weekdays_only).to_h : {}
    end

    def visitors_params
      list = params[:visitors]
      return [] unless list.is_a?(Array)

      # Aucun choix SMS ici : l'accord est donné par le visiteur lui-même, au kiosque ou par son lien (NOT-07).
      list.select { |v| v.is_a?(ActionController::Parameters) }.map { |v| v.permit(:public_id, :salutation, :first_name, :last_name, :company, :email, :phone, :locale).to_h }
    end

    # VIS-09 : à venir (attendues ou annulées, dès aujourd'hui : une annulée future n'est pas « passée », audit neutre du
    # 26/11), en cours (arrivées), passées (parties, absentes, ou attendues et annulées avant aujourd'hui).
    def filtered(scope)
      # Début du jour au fuseau du site par défaut de l'entité, jamais minuit UTC (recensement des bornes de jour, 29/11).
      today = Time.current.in_time_zone(default_site(current_tenant.sites.to_a)&.zone || Time.zone).beginning_of_day
      case TABS.include?(params[:tab]) ? params[:tab] : "upcoming"
      when "upcoming" then scope.where(status: [ "expected", "cancelled", VisitApproval::STATUS ]).where(scheduled_at: today..).order(:scheduled_at)
      when "current" then scope.where(status: "arrived").order(scheduled_at: :desc)
      else scope.where(status: %w[left no_show]).or(scope.where(status: [ "expected", "cancelled", VisitApproval::STATUS ], scheduled_at: ...today)).order(scheduled_at: :desc)
      end
    end

    def visit_json(visit, detail: false)
      zone = visit.site.zone
      json = { public_id: visit.public_id, scheduled_at: visit.scheduled_at.in_time_zone(zone).iso8601, duration_min: visit.duration_min,
               status: visit.status, late: visit.late?, site: visit.site.name, time_zone: visit.site.time_zone, visitor_type: visit.visitor_type.name,
               host: visit.anonymized? ? RetentionPurge::ANONYMOUS : visit.host_user.name, participants_count: visit.participants_count,
               visitors: visit.visit_visitors.map do |vv|
                 # Visite signée purgée (RGPD-02) : ni nom ni entreprise, même si la personne a une visite plus récente.
                 # Numéro de la VISITE (saisi à la borne ou donné par le lien), masqué (décision 23h18).
                 phone = visit.anonymized? ? nil : SmsConsent.visit_phone(vv)
                 visit.anonymized? ? { name: RetentionPurge::ANONYMOUS, company: nil, status: vv.status } : { name: vv.visitor.full_name, company: vv.visitor.company, status: vv.status, phone_masked: phone&.dig(:masked), phone_source: phone&.dig(:source) }
               end }
      json[:series] = visit.recurrence.present? || visit.recurrence_parent_id.present?
      return json unless detail

      # Écran de détail (VIS-08, NOT-02) : ce que l'acteur peut faire de cette visite, selon les mêmes règles que l'API.
      changeable = visit.status == "expected" && policy(visit).update?
      json.merge(purpose: visit.purpose, own: visit.host_user_id == current_user.id, announce: visit.announce,
                 announcement_title: visit.announcement_title, announcement_audience: visit.announcement_audience,
                 host_login: visit.anonymized? ? nil : visit.host_user.login,
                 recurrence: (visit.recurrence_parent || visit).recurrence, can_change: changeable,
                 can_invite: changeable && visit.ends_at + 24.hours >= Time.current,
                 # Liens du visiteur que l'acteur peut émettre depuis la fiche : participation par
                 # son identifiant public, finalités qui s'appliquent ; rien si la visite n'est plus modifiable.
                 visitor_links: changeable && visit.ends_at + 24.hours >= Time.current ? visitor_links_json(visit) : [],
                 host_choice: pundit_user.can?(Seuil::Permissions::VISITS_CREATE_ANY),
                 questionnaires: questionnaires_json(visit),
                 # ADM-13 : langue de chaque visiteur (modifiable avec la visite).
                 languages: visit.anonymized? ? [] : visit.visit_visitors.includes(:visitor).reject { |vv| vv.status == "cancelled" }.map do |vv|
                   { participation: vv.public_id, name: vv.visitor.full_name, locale: vv.visitor_locale }
                 end,
                 locales: current_tenant.locales, badges: badges_json(visit),
                 # Jour passé à la modification : l'écran compare d'après l'heure du serveur, jamais celle du poste, et sait
                 # où le serveur refusera (tp-m1 : au-delà de VisitChange::PAST_TOLERANCE avant maintenant).
                 server_time: Time.current.utc.iso8601(3), past_tolerance_min: (VisitChange::PAST_TOLERANCE / 60).to_i)
    end

    # V2-13 : numéros de badge des visiteurs présents de la visite, pour le poste d'accueil (badges.manage) en mode « numéro ».
    def badges_json(visit)
      return [] unless BadgeNumber.enabled?(current_tenant) && pundit_user.can?(Seuil::Permissions::BADGES_MANAGE)

      visit.check_ins.present.includes(:visitor).order(:arrived_at).map do |check_in|
        { check_in_id: check_in.public_id, name: check_in.visitor.full_name, badge_number: check_in.badge_number }
      end
    end

    def visitor_links_json(visit)
      visit.visit_visitors.includes(:visitor).reject { |vv| vv.status == "cancelled" }.map do |vv|
        { participation: vv.public_id, name: vv.visitor.full_name, purposes: VisitorLinks.purposes(visit, vv.visitor) }
      end
    end

    # Questionnaire de pré-visite et documents par visiteur (VIS-13), pour qui voit la visite.
    def questionnaires_json(visit)
      type = visit.visitor_type
      return [] unless type.pre_visit?

      fields = type.form_fields.reject(&:standard?).index_by(&:key)
      visit.visit_visitors.includes(:visitor, documents: { file_attachment: :blob }).map do |vv|
        { visitor: visit.anonymized? ? RetentionPurge::ANONYMOUS : vv.visitor.full_name, submitted_at: vv.questionnaire_at&.iso8601,
          answers: vv.questionnaire_answers.filter_map { |key, value| { label: fields[key].label, value: fields[key].display_value(value) } if fields.key?(key) },
          documents: vv.documents.select { |d| d.file.attached? }.map do |d|
            request = Array(type.document_requests).find { |r| r["key"] == d.request_key }
            { id: d.public_id, label: request ? type.document_label(request) : d.request_key, size: d.file.blob.byte_size,
              uploaded_at: d.uploaded_at.iso8601 }
          end }
      end
    end
  end
end
