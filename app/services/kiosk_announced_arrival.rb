# frozen_string_literal: true

# Arrivée d'un visiteur pré-annoncé (KIO-03) à partir d'un jeton d'arrivée (QR de l'invitation ou résultat de
# recherche) : signature, finalité, échéance, entité choisie, site de la tablette, visite encore attendue.
# Tout refus est neutre pour le visiteur et journalisé avec son seul motif (kiosk.qr_rejected), jamais la charge.
class KioskAnnouncedArrival
  attr_reader :visit_visitor, :check_in

  # `sms_reminders` : choix de la case « rappels de mes prochaines visites par SMS » (contrat SmsConsent : nil, true, false).
  def initialize(site:, kiosk:, tenant:, token:, signature: {}, tasks: [], safety_viewed: false, photo: {}, sms_reminders: nil)
    @sms_reminders = sms_reminders
    @safety_viewed = safety_viewed
    @photo = photo
    @tasks = tasks
    @signature = signature
    @site = site
    @kiosk = kiosk
    @tenant = tenant
    @token = token
  end

  # Retrouve la participation désignée par le jeton ; lève QrToken::Rejected sinon.
  def resolve!
    payload = @payload = QrToken.verify!(@token, :arrival)
    raise QrToken::Rejected, "tenant" unless payload.tenant_public_id == @tenant.public_id

    @origin = payload.origin

    @visit_visitor = VisitVisitor.includes(:visitor, visit: %i[host_user visitor_type site]).find_by(public_id: payload.public_id)
    raise QrToken::Rejected, "unknown" if @visit_visitor.nil?
    raise QrToken::Rejected, "superseded" if superseded?(payload, @visit_visitor.visit)

    @visit_visitor = todays_occurrence(@visit_visitor)
    raise QrToken::Rejected, "site" unless @visit_visitor.visit.site_id == @site.id
    raise QrToken::Rejected, "cancelled" if @visit_visitor.visit.status == "cancelled" || @visit_visitor.status == "cancelled"
    # Visite repassée « à approuver » (hôte ou date changés après une approbation, VIS-16) : son ancien QR ne vaut plus
    # (relecture de sécurité finale du 27/11, MEDIUM 1 ; même règle que le poste d'accueil, DeskCheckIn).
    raise QrToken::Rejected, "pending_approval" if @visit_visitor.visit.status == VisitApproval::STATUS
    raise QrToken::Rejected, "used" unless @visit_visitor.status == "expected"

    self
  rescue QrToken::Rejected => e
    Seuil::Audit.record("kiosk.qr_rejected", subject: @site, after: { "reason" => e.reason, "purpose" => "arrival" })
    raise
  end

  # QR d'un créneau qui n'est plus celui de la visite (VIS-08 : visite déplacée depuis l'envoi, Axionyx 28/11 20h06) :
  # refusé, le visiteur présente le QR de l'e-mail « Visite modifiée ». Ancien QR sans créneau (émis avant ce contrôle) :
  # refusé seulement si une visite unique a changé depuis (SEQUENCE > 0) ; une série tronquée garde ses QR d'origine.
  def superseded?(payload, visit)
    return payload.slot != visit.scheduled_at.to_i if payload.slot

    visit.calendar_sequence.positive? && visit.recurrence.nil? && visit.recurrence_parent_id.nil?
  end

  # Règlements que la tablette fait signer à ce pré-annoncé, exactement ceux que l'arrivée exige et enregistre (KIO-05).
  # Même dispense que l'arrivée (dispense_visitor : au téléphone, invitation seulement).
  def policies_to_sign = replay.policies_to_sign(@site.site_tenant_for(@tenant), dispense_visitor)

  # Visiteur qu'une signature valable peut dispenser (KIO-05) : celui du jeton ; mais depuis le TÉLÉPHONE (KIO-14), jamais
  # pour un jeton qui ne vient pas d'une invitation (recherche par e-mail, ancien jeton sans origine ; décision de 22h28).
  def dispense_visitor
    resolve! unless @visit_visitor
    @payload.dispense_allowed?(remote: Current.kiosk_remote.present?) ? @visit_visitor.visitor : nil
  end

  # Chemin du pré-annoncé rejoué sur le parcours servi (E4) : fait « attendu », visiteur reconnu par son jeton, aucune
  # réponse (la tablette ne lui présente pas le formulaire) ; documents dus compris (E-M2).
  def replay
    resolve! unless @visit_visitor
    @replay ||= Journey::Replay.new(@visit_visitor.visit.visitor_type, site_tenant: @site.site_tenant_for(@tenant),
                                                                      visitor: @visit_visitor.visitor, announced: true,
                                                                      invitation: @origin == QrToken::INVITATION)
  end

  # QR d'une série (VIS-06) : il désigne l'occurrence du jour pour le même visiteur, si elle existe.
  def todays_occurrence(visit_visitor)
    visit = visit_visitor.visit
    return visit_visitor if visit.recurrence.nil? && visit.recurrence_parent_id.nil?

    zone = visit.site.zone
    today = VisitRecurrence.series(visit).on_day(Time.current.in_time_zone(zone).to_date, zone).where(site_id: visit.site_id).first
    return visit_visitor if today.nil?

    VisitVisitor.includes(:visitor, visit: %i[host_user visitor_type site]).find_by(visit: today, visitor_id: visit_visitor.visitor_id) || visit_visitor
  end

  # Tâches de l'intervenant (VIS-11) si le parcours les présente : une obligatoire non confirmée refuse l'arrivée
  # (« adressez-vous à l'accueil », Q-L3-8).
  def task_list
    visit = @visit_visitor.visit
    return nil unless replay.step?(:tasks)

    tasks = TaskList.for(visit, @visit_visitor.visitor)
    raise KioskArrival::Invalid, { "tasks" => I18n.t("kiosk_tasks.required") } if TaskList.missing_required?(tasks, @tasks)

    tasks
  end

  def arrive!
    resolve! unless @visit_visitor
    signing = (PolicySigning.new(site_tenant: @site.site_tenant_for(@tenant), visitor_for_dispense: dispense_visitor,
                                 image: @signature[:image], accepted: @signature[:policies], locale: I18n.locale, kinds: replay.path_policy_kinds, remote: replay.no_dispense) if replay.step?(:policy))
    signing&.validate!
    tasks = task_list
    visitor_type = @visit_visitor.visit.visitor_type
    # Consignes de sécurité (KIO-12) dues et non vues : arrivée refusée.
    if SafetyBriefing.due?(visitor_type, dispense_visitor, on_path: replay.step?(:safety), site_tenant: @site.site_tenant_for(@tenant)) && !@safety_viewed
      raise KioskArrival::Invalid, { "safety" => I18n.t("kiosk.safety.required") }
    end
    photo = begin
      VisitorPhoto.prepare(tenant: @tenant, visitor_type: visitor_type, data_url: @photo[:image], consent: @photo[:consent], on_path: replay.step?(:photo))
    rescue VisitorPhoto::Invalid
      raise KioskArrival::Invalid, { "photo" => I18n.t("kiosk.photo.invalid") }
    end

    ActiveRecord::Base.transaction do
      @check_in = ArrivalRecorder.announced!(@visit_visitor, site: @site, origin: "kiosk", kiosk: @kiosk, journey_version: replay.version)
      @check_in.update!(safety_viewed_at: Time.current) if @safety_viewed && replay.step?(:safety)
      VisitorPhoto.attach!(@check_in, photo, tenant: @tenant, locale: I18n.locale)
      # Réponses du questionnaire de pré-visite (VIS-13) reprises sur le passage : rien à ressaisir à l'arrivée.
      # Seules les clés des champs ACTUELS du type (revue vis13_kio12video) : un champ supprimé depuis l'envoi n'est pas recopié.
      answers = @visit_visitor.questionnaire_answers.slice(*visitor_type.form_fields.map(&:key))
      @check_in.update!(answers: answers) if answers.any?
      signing&.record!(visitor: @check_in.visitor, check_in: @check_in)
      TaskList.confirm!(tasks, @tasks, via: "kiosk") if tasks
      SmsConsent.apply_kiosk!(visitor: @check_in.visitor, visitor_type: visitor_type, value: @sms_reminders, subject: @check_in.visit)
    end
    self
  end
end
