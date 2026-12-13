# frozen_string_literal: true

# Arrivée et départ enregistrés par la réception au poste d'accueil (REC-04), sous la portée de l'entité courante :
# - visiteur attendu (participation du jour) ou visiteur sans rendez-vous (formulaire de son type, hôte de l'entité
#   disponible sur ce site, comme au kiosque) ; passage d'origine « desk », acteur journalisé ;
# - règlement (Q-L2-3) : si une signature valable manque, la réception tend sa tablette au visiteur (signature au
#   doigt, via « desk ») ou coche « règlement remis sur papier » (journalisé, sans image, ne dispense pas la fois
#   suivante) ; sinon l'arrivée est refusée avec la liste des règlements à présenter ;
# - mêmes effets que le kiosque ensuite (ArrivalRecorder.after_arrival! : NOT-01, puis badge, Wi-Fi, étiquette).
class DeskCheckIn
  Invalid = KioskArrival::Invalid

  # Règlements à présenter avant l'arrivée : levée avec la liste quand rien n'est fourni.
  class PolicyRequired < StandardError
    attr_reader :policies

    def initialize(policies)
      @policies = policies
      super("règlement à signer")
    end
  end

  # Tâches obligatoires de l'intervenant à confirmer avec lui (VIS-11, Q-L3-8) : levée avec la liste à présenter.
  class TasksRequired < StandardError
    attr_reader :tasks

    def initialize(tasks)
      @tasks = tasks
      super("tâches à confirmer")
    end
  end

  attr_reader :check_in

  def initialize(site:, signature: {}, paper_policy: false, tasks_confirmed: false)
    @site = site
    @signature = signature
    @paper_policy = paper_policy
    @tasks_confirmed = tasks_confirmed
  end

  def arrive_expected!(visit_visitor)
    visit = visit_visitor.visit
    raise Invalid, { "visit" => I18n.t("app.check_ins.not_today") } unless visit.site_id == @site.id && today?(visit)
    # Visite encore à approuver (VIS-16) : pas d'arrivée au poste non plus (audit neutre du 26/11).
    unless visit_visitor.status == "expected" && !%W[cancelled #{VisitApproval::STATUS}].include?(visit.status)
      raise Invalid, { "visit" => I18n.t("app.check_ins.not_expected") }
    end

    signing = signing_for(visit.visitor_type, visit_visitor.visitor)
    tasks = TaskList.for(visit, visit_visitor.visitor)
    pending = tasks.reject(&:confirmed?)
    raise TasksRequired, TaskList.present(tasks).reject { |t| t[:confirmed] } if pending.any?(&:required) && !@tasks_confirmed
    ActiveRecord::Base.transaction do
      @check_in = ArrivalRecorder.announced!(visit_visitor, site: @site, origin: "desk", audit: policy_audit(signing))
      record_policy!(signing)
      TaskList.confirm!(tasks, tasks.each_index.map { |i| "t#{i}" }, via: "desk") if pending.any? && @tasks_confirmed
    end
    self
  rescue QrToken::Rejected
    raise Invalid, { "visit" => I18n.t("app.check_ins.not_expected") }
  end

  def walk_in!(visitor_type:, answers:, host_login:, participants: nil)
    form = FormAnswers.new(visitor_type, answers, screens: %w[identity form])
    errors = form.valid? ? {} : form.errors.dup
    count = participants_count(visitor_type, participants, errors)
    person = host(host_login, errors)
    raise Invalid, errors if errors.any?

    # Fiche et passage sous le verrou de l'identité, comme à la borne (ArrivalRecorder.with_identity_lock).
    ArrivalRecorder.with_identity_lock(Visitor.normalize_name(form.identity["last_name"], form.identity["first_name"])) do
      visitor = Visitor.match_shared(form.identity)
      visitor = visitor ? visitor.tap { |v| v.assign_attributes(form.identity.select { |key, _| v[key].blank? }) } : Visitor.new(form.identity)
      strong = visitor.persisted? && Visitor.match_strong(form.identity) == visitor
      signing = signing_for(visitor_type, strong ? visitor : nil)
      templates = TaskList.present_templates(visitor_type)
      raise TasksRequired, templates if templates.any? { |t| t[:required] } && !@tasks_confirmed

      ActiveRecord::Base.transaction do
        host_user = User.find_by(login: person.login) || Authentication::DirectorySync.new.upsert(person)
        @check_in = ArrivalRecorder.walk_in!(site: @site, visitor: visitor, host_user: host_user, visitor_type: visitor_type,
                                             origin: "desk", answers: form.custom, participants: count, audit: policy_audit(signing))
        record_policy!(signing)
        TaskList.confirm!(TaskList.for(@check_in.visit, @check_in.visitor), templates.pluck(:id), via: "desk") if templates.any? && @tasks_confirmed
      end
    end
    self
  end

  # Départ d'un passage encore ouvert de ce site.
  def depart!(check_in)
    ActiveRecord::Base.transaction do
      check_in.lock!
      raise Invalid, { "check_in" => I18n.t("app.check_ins.already_left") } unless check_in.left_at.nil? && check_in.site_id == @site.id

      @check_in = ArrivalRecorder.depart!(check_in, origin: "desk")
    end
    self
  end

  private

  def today?(visit)
    visit.scheduled_at.in_time_zone(@site.zone).to_date == Time.current.in_time_zone(@site.zone).to_date
  end

  # nil si rien n'est à signer ; [:paper, policies] ou [:signature, PolicySigning] sinon ; PolicyRequired si la
  # réception n'a fourni ni signature ni papier.
  # Au poste, aucune réponse ne fait éviter le règlement : toute étape « règlement » du parcours servi compte (tous
  # chemins), avec les documents dus du visiteur (E4, E-M2).
  def signing_for(visitor_type, visitor)
    site_tenant = @site.site_tenant_for(ActsAsTenant.current_tenant)
    source = Journey::Published.for(visitor_type, site_tenant: site_tenant)
    return nil unless source.steps.include?("policy")

    replay = Journey::Replay.new(visitor_type, site_tenant: site_tenant, visitor: visitor, source: source)
    kinds = Journey::Replay.path_policy_kinds(source.document["nodes"].select { |node| node["kind"] == "step" }, replay.due_kinds)
    pending = PolicySigning.pending(site_tenant, visitor).select { |policy| kinds.nil? || kinds.include?(policy.kind) }
    return nil if pending.empty?
    return [ :paper, pending ] if @paper_policy && @signature[:image].blank?
    raise PolicyRequired, pending if @signature[:image].blank?

    signing = PolicySigning.new(site_tenant: site_tenant, visitor_for_dispense: visitor, image: @signature[:image],
                                accepted: @signature[:policies], locale: I18n.locale, kinds: kinds)
    signing.validate!
    [ :signature, signing ]
  end

  def policy_audit(signing)
    signing ? { "policy" => signing.first.to_s } : {}
  end

  def record_policy!(signing)
    case signing&.first
    when :signature then signing.last.record!(visitor: @check_in.visitor, check_in: @check_in, via: "desk")
    when :paper
      Seuil::Audit.record("policy.paper_acknowledged", subject: @check_in,
                                                       after: { "policies" => signing.last.map { |p| { "kind" => p.kind, "version" => p.version } } })
    end
  end

  def participants_count(visitor_type, participants, errors)
    return 1 unless visitor_type.group_visit

    count = Integer(participants.to_s, exception: false)
    return count if count&.between?(1, VisitorType::PARTICIPANTS_MAX)

    errors["participants_count"] = I18n.t(participants.blank? ? "app.forms.blank" : "app.forms.invalid")
    nil
  end

  def host(login, errors)
    login = login.to_s.strip.downcase
    if login.blank?
      errors["host"] = I18n.t("app.forms.blank")
      return nil
    end

    person = TenantDirectory.new(ActsAsTenant.current_tenant).person(login)
    settings = @site.site_tenant_for(ActsAsTenant.current_tenant)&.site_settings
    return person if person && settings&.host_allowed?(person.login)

    errors["host"] = I18n.t("app.forms.invalid")
    nil
  rescue Seuil::Adapters::Directory::Base::Unavailable
    errors["host"] = I18n.t("app.check_ins.directory_unavailable")
    nil
  end
end
