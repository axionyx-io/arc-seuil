# frozen_string_literal: true

# Arrivée d'un visiteur sans rendez-vous au kiosque (KIO-04) : formulaire du type validé côté serveur (ADM-05),
# hôte choisi parmi les hôtes de l'entité disponibles sur ce site (ADM-03), puis, en une transaction :
# visiteur du carnet partagé (rapproché s'il existe), visite « arrived », participation et passage d'origine
# « kiosk ». Appelé sous la portée de l'entité choisie (KioskApp::SiteScope), jamais sur tout le site.
class KioskArrival
  class Invalid < StandardError
    attr_reader :errors, :other_person

    # other_person (revue N6) : jeton refusé pour une autre personne (prénom ET nom changés) ; la tablette oublie alors la
    # fiche montrée et le jeton, et renvoie l'arrivée comme une nouvelle personne ordinaire.
    def initialize(errors, other_person: false)
      @errors = errors
      @other_person = other_person
      super("arrivée refusée")
    end
  end

  # returning : fiche « déjà venu » gardée pour cette arrivée (nil si retirée, ReturningIdentity).
  attr_reader :check_in, :host_user, :returning

  # Chemin d'un visiteur sans rendez-vous d'après ce qu'il a saisi (identité, réponses) : le même pour l'écran du
  # règlement (/kiosk/policies), la réponse d'identification (faits servis) et l'arrivée. remote : depuis le téléphone,
  # le visiteur n'est jamais reconnu (KIO-14, MEDIUM 2 du 27/11).
  # returning : fiche désignée par le jeton « returning » du lot A, déjà vérifiée par le contrôleur
  # (KioskApp::ReturningParam#returning_visitor : finalité, échéance, entité, carnet ; refus journalisé). Ce qu'elle prête
  # à la saisie : ReturningIdentity (champs vides seulement, jamais le numéro ; jeton retiré si le nom ou l'e-mail tapés
  # reconnaissent une autre fiche ; Axionyx 07/12 15h54). « Déjà venu » est vrai seulement si elle est gardée.
  def self.replay_for(site:, visitor_type:, answers:, remote: false, returning: nil)
    site_tenant = site.site_tenant_for(ActsAsTenant.current_tenant)
    source = Journey::Published.for(visitor_type, site_tenant: site_tenant)
    answers = (answers.respond_to?(:to_unsafe_h) ? answers.to_unsafe_h : answers.to_h).stringify_keys
    returning = remote ? nil : ReturningIdentity.keep(returning, answers, site: site)
    answers = ReturningIdentity.fill(answers, returning)
    form = FormAnswers.new(visitor_type, answers, screens: source.steps & %w[identity form], messages: "kiosk.forms")
    form.valid? # lit et type identité et réponses (erreurs gardées pour l'arrivée)
    strong = returning || (remote ? nil : Visitor.match_strong(form.identity))
    [ Journey::Replay.new(visitor_type, site_tenant: site_tenant, visitor: strong, answers: form.custom, source: source,
                          returning: returning.present?),
      form, strong, site_tenant ]
  end

  def initialize(site:, kiosk:, visitor_type:, answers:, host_login:, signature: {}, participants: nil, tasks: [],
                 safety_viewed: false, photo: {}, sms_consent: false, sms_reminders: nil, returning: nil, new_person: false,
                 directory: TenantDirectory.new(ActsAsTenant.current_tenant), remote: Current.kiosk_remote.present?)
    @remote = remote
    @returning = returning
    @new_person = new_person
    @sms_consent = sms_consent
    @sms_reminders = sms_reminders # true : accord durable ; false : retrait (case montrée, décochée) ; nil : case absente
    @safety_viewed = safety_viewed
    @photo = photo
    @tasks = tasks
    @signature = signature
    @participants = participants
    # host_login : login déjà extrait du jeton d'hôte opaque (TenantDirectory.host_from_token).
    @site = site
    @kiosk = kiosk
    @visitor_type = visitor_type
    @answers = answers
    @host_login = host_login.to_s.strip.downcase
    @directory = directory
  end

  def call
    # Jeton « returning » retiré si l'identité tapée reconnaît une autre fiche ; le refus est journalisé avec l'arrivée
    # enregistrée seulement (une fois par arrivée, E-2), jamais pour une tentative refusée.
    offered = @offered_returning = @returning
    unless @remote
      @returning = ReturningIdentity.keep(@returning, (@answers.respond_to?(:to_unsafe_h) ? @answers.to_unsafe_h : @answers.to_h),
                                          site: @site)
    end
    refused = offered.present? && @returning.nil?
    # Revue N7 : renvoi de la tablette après un refus « autre personne » (new_person, jeton GARDÉ) : jeton traité comme
    # refusé (fiche montrée contrôlée par la liste, refus journalisé une fois avec l'arrivée), saisie prise telle quelle
    # (la tablette a déjà vidé les valeurs préremplies non touchées), rien proposé ni écrit sur la fiche montrée.
    # new_person sans jeton valide : ignoré (aucun jeton à refuser).
    if @new_person && offered.present? && !refused
      @returning = nil
      refused = true
    end
    @other_person = refused && (@new_person || other_person?(offered))
    @answers = without_untouched_prefill(offered) if @other_person && !@new_person
    # Chemin effectif (ADM-14, V2-14) : rejoué sur le parcours servi avec les réponses et les faits du serveur (E4).
    # Téléphone (KIO-14) : mêmes faits que ses écrans (/kiosk/policies, presence_check), visiteur jamais reconnu.
    @replay, form, strong, = self.class.replay_for(site: @site, visitor_type: @visitor_type, answers: @answers, remote: @remote,
                                                   returning: @returning)
    errors = form.errors.dup
    errors["host"] = I18n.t("kiosk.forms.blank") if @host_login.blank?
    # Numéro tapé : celui de CETTE visite seulement, marqué « saisi à la borne » (décision de 23h18) ; la fiche « déjà
    # venu » ne prête jamais son numéro (ReturningIdentity, Axionyx 07/12 15h54).
    # La fiche gardée prête son numéro à la VALIDATION seulement (ReturningIdentity.fill) : numéro tapé = saisie brute.
    @typed_phone = raw_answer("phone").present? ? form.identity["phone"] : nil
    participants = participants_count(errors)
    @skipped = @replay.skipped
    errors["tasks"] = I18n.t("kiosk_tasks.required") if tasks_missing?
    # Consignes de sécurité (KIO-12) dues et non vues : arrivée refusée, retour à l'écran des consignes.
    if SafetyBriefing.due?(@visitor_type, strong, on_path: step?(:safety), site_tenant: @site.site_tenant_for(ActsAsTenant.current_tenant)) && !@safety_viewed
      errors["safety"] = I18n.t("kiosk.safety.required")
    end
    person = resolve_host(errors)
    @photo_bytes = photo_bytes(errors)
    raise Invalid.new(errors, other_person: @other_person.present?) if errors.any?

    # Fiche et passage sous le verrou de l'identité (deux validations simultanées de la même personne : une seule fiche,
    # un seul passage ; ArrivalRecorder.with_identity_lock).
    ArrivalRecorder.with_identity_lock(Visitor.normalize_name(form.identity["last_name"], form.identity["first_name"])) do
      visitor = matched_visitor(form)
      signing = policy_signing(form, visitor)
      signing&.validate!
      ActiveRecord::Base.transaction do
        persist!(form, person, visitor, signing, participants)
        ReturningIdentity.journal_refusal(offered, site: @site) if refused
      end
    end
    self
  end

  private

  # Toute visite a un hôte (l'écran « host » est obligatoire dans un parcours, ADM-04). Il doit appartenir à l'entité et être disponible sur ce site ; sinon, refus neutre (« non valable »).
  def resolve_host(errors)
    return nil if @host_login.blank?

    person = @directory.person(@host_login)
    settings = @site.site_tenant_for(ActsAsTenant.current_tenant)&.site_settings
    if person.nil? || settings.nil? || !settings.host_allowed?(person.login)
      errors["host"] = I18n.t("kiosk.forms.invalid")
      return nil
    end
    person
  end

  # Profil existant : le kiosque ne fait que compléter les champs vides, il n'écrase jamais ce que la réception
  # ou un hôte a saisi (relecture b07). Le rapprochement sert aussi à savoir si une signature est encore valable.
  # Décision d'Axionyx de 23h18 (A) : un numéro tapé au kiosque appartient à la VISITE seulement ; aucune identification
  # ne l'écrit sur la fiche du contact (ni fiche sans numéro, ni fiche qui en a un, ni nouvelle fiche).
  # Point 2 de la fiche V2 : la borne n'écrit JAMAIS la fiche d'une personne déjà venue (jeton gardé) ; ce qu'elle a
  # déclaré part avec le passage (declared_*) et, s'il diffère, devient une proposition à l'accueil.
  # Revue N5 : dès qu'une fiche a été montrée (jeton gardé ou refusé), la borne n'écrit JAMAIS une fiche existante, pas
  # même pour compléter un champ vide ; sans fiche montrée, la complétion des champs vides reste la règle de l'arrivée.
  def matched_visitor(form)
    identity = form.identity.except("phone")
    return @returning if @returning

    visitor = Visitor.match_shared(form.identity)
    return Visitor.new(identity) if visitor.nil?
    return visitor if @offered_returning

    visitor.tap { |v| v.assign_attributes(identity.select { |key, _| v[key].blank? }) }
  end

  # Règlements à signer (KIO-05) si le parcours comporte l'écran « policy ».
  def policy_signing(form, visitor)
    return nil unless step?(:policy)

    site_tenant = @site.site_tenant_for(ActsAsTenant.current_tenant)
    # Seule une correspondance forte (même nom + même e-mail) dispense de signer (relecture b09) ; jamais depuis le
    # téléphone (KIO-14, décision Axionyx 02/12 22h00, point 1).
    strong = !@remote && visitor.persisted? && (visitor == @returning || Visitor.match_strong(form.identity) == visitor)
    PolicySigning.new(site_tenant: site_tenant, visitor_for_dispense: strong ? visitor : nil, image: @signature[:image],
                      accepted: @signature[:policies], locale: I18n.locale, kinds: @replay.path_policy_kinds, remote: @remote)
  end

  # Groupe (KIO-10) : le responsable indique le nombre de participants (1 à 500) ; sinon une personne.
  def participants_count(errors)
    return 1 unless @visitor_type.group_visit

    count = Integer(@participants.to_s, exception: false)
    return count if count&.between?(1, VisitorType::PARTICIPANTS_MAX)

    errors["participants_count"] = I18n.t(@participants.blank? ? "kiosk.forms.blank" : "kiosk.forms.invalid")
    nil
  end

  def persist!(form, person, visitor, signing, participants)
    contact_created = visitor.new_record?
    @host_user = User.find_by(login: person.login) || Authentication::DirectorySync.new.upsert(person)
    @check_in = ArrivalRecorder.walk_in!(site: @site, visitor: visitor, host_user: @host_user, visitor_type: @visitor_type,
                                         origin: "kiosk", kiosk: @kiosk, answers: form.custom, participants: participants,
                                         skipped_screens: @skipped, journey_version: @replay.version)
    signing&.record!(visitor: @check_in.visitor, check_in: @check_in)
    record_declared_identity!(contact_created)
    propose_corrections!(contact_created)
    @check_in.presented_card = @offered_returning
    @check_in.update!(safety_viewed_at: Time.current) if @safety_viewed && step?(:safety)
    VisitorPhoto.attach!(@check_in, @photo_bytes, tenant: ActsAsTenant.current_tenant, locale: I18n.locale)
    TaskList.confirm!(TaskList.for(@check_in.visit, @check_in.visitor), @tasks, via: "kiosk") if step?(:tasks)
    keep_visit_number!
    record_sms_consent!
  end

  # Fiche montrée à la borne (jeton « returning » présenté, gardé ou non) : civilité, entreprise et fonction DÉCLARÉES
  # aujourd'hui, portées par le passage (point 2 de la fiche V2, B4), imprimées à la place de la fiche.
  def record_declared_identity!(contact_created)
    return if @offered_returning.nil?

    declared = answers_for_passage(contact_created).select { |key, value| %w[salutation company job_title].include?(key) && VisitorCorrection.valid_value?(key, value) }
    @check_in.update!(declared_salutation: declared["salutation"], declared_company: declared["company"], declared_job_title: declared["job_title"])
  end

  # Revue N4 : jeton retiré et passage sur une fiche B qui EXISTAIT : la fiche montrée (A) était préremplie ; une valeur
  # renvoyée telle quelle est celle de A, pas une déclaration de B. Seuls les champs que la personne a CHANGÉS par
  # rapport à A comptent alors (déclarés sur le passage, imprimés, proposés à B) ; le reste suit la fiche B.
  # Ailleurs (fiche montrée gardée, ou fiche créée par la borne à partir de la saisie) : toute la saisie montrée.
  def answers_for_passage(contact_created)
    return shown_answers unless other_existing_record?(contact_created)

    shown_answers.reject { |key, value| VisitorCorrection.same?(key, @offered_returning[key].to_s, value, ActsAsTenant.current_tenant) }
  end

  def other_existing_record?(contact_created)
    @offered_returning && @returning.nil? && !contact_created && @check_in.visitor_id != @offered_returning.id
  end

  # Saisie BRUTE des champs montrés sur la fiche (revue H1) : un champ masqué par le type choisi reste déclaré à la
  # borne (imprimé, contrôlé par la liste de surveillance, proposé à l'accueil), jamais un champ que la fiche ne montrait
  # pas (requête fabriquée).
  def shown_answers
    @shown_answers ||= ReturningCard.keys.to_h { |key| [ key, raw_answer(key).to_s.squish ] }.compact_blank
  end

  # Point 2 de la fiche V2 : fiche montrée (jeton valable à la confirmation, gardé ou retiré ensuite) et au moins un champ
  # corrigé ⇒ UNE proposition à l'accueil, sur la fiche montrée ; jamais écrite ici. Journal : clés seules.
  def propose_corrections!(contact_created)
    card = @offered_returning
    return if card.nil? || @remote
    # Revue N5 : prénom ET nom changés = une autre personne ; rien n'est proposé sur la fiche montrée (jamais A renommée
    # en une autre personne), comme pour une fiche existante (N2), sauf la proposition à la fiche du passage ci-dessous.
    return if @other_person && !other_existing_record?(contact_created)

    # N2 : jeton retiré et passage sur une fiche qui EXISTAIT (la borne a retrouvé une autre personne) :
    # ce sont les données de cette personne-là ; la proposition vise la fiche du PASSAGE, jamais la fiche montrée.
    card = @check_in.visitor if other_existing_record?(contact_created)
    changes = VisitorCorrection.diff(card, answers_for_passage(contact_created))
    # Rappels SMS demandés (case cochée) sur la fiche GARDÉE qui ne les a pas encore : posés par « Appliquer » seulement.
    if @sms_reminders == true && @returning == card && card.sms_consent_at.nil? &&
       SmsConsentOffer.reminders?(visitor_type: @visitor_type, visitor: card)
      changes[VisitorCorrection::SMS_REMINDERS] = [ nil, "requested" ]
    end
    return if changes.empty?

    correction = VisitorCorrection.create!(visitor: card, check_in: @check_in, proposed_changes: changes,
                                           kiosk_contact_created: contact_created && @check_in.visitor_id != card.id)
    Seuil::Audit.record("kiosk.visitor_correction_proposed", subject: @site,
                                                             after: { "correction" => correction.public_id, "fields" => changes.keys })
  end

  # Revue N5, règle de la fiche C : jeton refusé et prénom ET nom tapés tous deux différents de ceux de la fiche montrée
  # A = une autre personne ; les valeurs de A préremplies et renvoyées telles quelles ne valent RIEN : retirées de la
  # saisie avant validation, rapprochement et création (C ne reçoit que ce qui a été changé ou tapé ; un champ
  # obligatoire ainsi vidé est redemandé par la borne). Un seul des deux changé (A qui corrige son nom) : la saisie reste
  # entière et C garde les valeurs préremplies. E-mail et téléphone ne sont jamais préremplis.
  def other_person?(offered)
    answers = (@answers.respond_to?(:to_unsafe_h) ? @answers.to_unsafe_h : @answers.to_h).stringify_keys
    %w[first_name last_name].all? { |key| Visitor.normalize_name(answers[key].to_s) != Visitor.normalize_name(offered[key].to_s) }
  end

  def without_untouched_prefill(offered)
    answers = (@answers.respond_to?(:to_unsafe_h) ? @answers.to_unsafe_h : @answers.to_h).stringify_keys
    tenant = ActsAsTenant.current_tenant
    ReturningCard::CLEAR_KEYS.each_with_object(answers) do |key, kept|
      shown = offered[key].to_s
      typed = kept[key].to_s.squish
      kept[key] = "" if shown.present? && typed.present? && VisitorCorrection.same?(key, shown, typed, tenant)
    end
  end

  def raw_answer(key)
    answers = @answers.respond_to?(:to_unsafe_h) ? @answers.to_unsafe_h : @answers.to_h
    answers.stringify_keys[key].to_s.strip.presence
  end

  # Numéro tapé et joignable : toujours gardé sur la participation, case cochée ou non (SMS-M6) ; la vraie évacuation
  # l'atteint (numéro de la visite d'abord), sans qu'aucun accord soit posé.
  def keep_visit_number!
    number = Seuil::Adapters::Sms::PhoneNumber.sendable(@typed_phone, ActsAsTenant.current_tenant)
    return if number.nil?

    VisitVisitor.where(visit_id: @check_in.visit_id, visitor_id: @check_in.visitor_id).update_all(sms_phone: number, sms_phone_source: "kiosk", updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # Accords SMS donnés par le visiteur lui-même à la borne (NOT-07), PAR USAGE, selon
  # la règle unique SmsConsentOffer, pour un numéro qu'il vient de saisir et que l'entité peut joindre ; journalisés sans
  # le numéro :
  # - case Wi-Fi : le SMS Wi-Fi de CETTE visite seulement (sms_wifi_consent) ;
  # - case des rappels (accord durable du contact, Visitor#sms_consent_at) : cochée, l'accord est posé ; montrée et
  #   décochée, un accord existant est RETIRÉ (retrait à la borne).
  def record_sms_consent!
    visitor = @check_in.visitor
    tenant = ActsAsTenant.current_tenant
    # Numéro saisi à CETTE arrivée d'abord (le contact peut en avoir un ancien, contrôle du code m-c), sinon celui du contact.
    number = Seuil::Adapters::Sms::PhoneNumber.sendable(@typed_phone, tenant) || Seuil::Adapters::Sms::PhoneNumber.sendable(visitor.phone, tenant)
    if @sms_consent && number && SmsConsentOffer.wifi?(visitor_type: @visitor_type, site_tenant: @site.site_tenant_for(tenant))
      VisitVisitor.find_by!(visit_id: @check_in.visit_id, visitor_id: visitor.id).update!(sms_wifi_consent: true)
      Seuil::Audit.record("visit.sms_consent", subject: @check_in.visit, after: { "consent" => true, "via" => "kiosk", "scope" => "wifi" })
    end
    # Sans rendez-vous, le contact n'est pas reconnu avant l'envoi : la case des rappels n'y est jamais proposée, donc aucun
    # accord durable n'y naît (décision 22h51) ; seul un retrait explicite (« false ») est appliqué.
    # « Déjà venu » (point 2 de la fiche V2, décision sur l'accord SMS) : la borne ne pose JAMAIS
    # l'accord durable (quelqu'un qui tape l'e-mail d'un autre l'abonnerait) ; coché, il entre dans la proposition à
    # l'accueil (propose_corrections!). Le RETRAIT reste immédiat, seule exception : il ne fait que protéger la personne.
    # Jeton retiré : ni accord ni retrait sur la fiche montrée (le passage est sur une autre fiche).
    value = @sms_reminders == true ? nil : @sms_reminders
    SmsConsent.apply_kiosk!(visitor: visitor, visitor_type: @visitor_type, value: value,
                            subject: @check_in.visit, phone: @typed_phone)
  end

  # Photo consentie (KIO-11) contrôlée et ré-encodée avant toute écriture ; une image refusée ramène à l'écran photo.
  def photo_bytes(errors)
    return nil unless step?(:photo)

    VisitorPhoto.prepare(tenant: ActsAsTenant.current_tenant, visitor_type: @visitor_type, data_url: @photo[:image], consent: @photo[:consent], on_path: true)
  rescue VisitorPhoto::Invalid
    errors["photo"] = I18n.t("kiosk.photo.invalid")
    nil
  end

  def step?(step) = @replay.step?(step)

  # Tâches de l'intervenant (VIS-11) : une obligatoire du modèle non confirmée refuse l'arrivée (Q-L3-8).
  def tasks_missing?
    return false unless step?(:tasks)

    @visitor_type.task_templates.each_with_index.any? { |task, index| task["required"] && !@tasks.include?("t#{index}") }
  end
end
