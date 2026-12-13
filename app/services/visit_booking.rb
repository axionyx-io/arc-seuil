# frozen_string_literal: true

# Pré-enregistrement d'une visite au back-office (VIS-01, VIS-02) : site de l'entité, type, date et heure dans le
# fuseau du site, durée, motif (chiffré), hôte de l'entité, un ou plusieurs visiteurs (carnet ou saisie). Le
# visiteur saisi par un hôte rejoint son carnet privé, celui saisi par la réception le carnet partagé (VIS-10).
# Sous la portée de l'entité courante ; audit visit.created.
class VisitBooking
  class Invalid < StandardError
    attr_reader :errors

    def initialize(errors)
      @errors = errors
      super("visite refusée")
    end
  end

  # Une visite de groupe peut être importée (VIS-07) : même plafond que l'import (500 lignes, plan §4.5).
  MAX_VISITORS = VisitorImport::MAX_ROWS
  MAX_PARTICIPANTS = 1000

  attr_reader :visit

  def initialize(actor:, context:, attributes:, visitors:, recurrence: {})
    @recurrence_params = recurrence
    @actor = actor
    @context = context
    @attributes = attributes.to_h.stringify_keys
    @visitors = Array(visitors).map { |v| v.to_h.stringify_keys }
  end

  # Valide et prépare la visite sans rien enregistrer (le contrôleur l'autorise avant l'écriture), puis save!.
  def call
    prepare!
    save!
  end

  def prepare!
    errors = {}
    site = Site.where(id: SiteTenant.where(tenant_id: ActsAsTenant.current_tenant.id).select(:site_id))
               .find_by(public_id: @attributes["site"].to_s)
    errors["site"] = I18n.t("app.forms.invalid") if site.nil?
    type = VisitorType.active.find_by(public_id: @attributes["visitor_type"].to_s)
    errors["visitor_type"] = I18n.t("app.forms.invalid") if type.nil?
    scheduled_at = parse_time(site)
    errors["scheduled_at"] = I18n.t("app.forms.invalid") if site && scheduled_at.nil?
    host = resolve_host(errors)
    errors["visitors"] = I18n.t("app.forms.blank") if @visitors.empty?
    errors["visitors"] = I18n.t("app.forms.too_many", count: MAX_VISITORS) if @visitors.size > MAX_VISITORS
    participants = Integer(@attributes["participants_count"].presence || 0, exception: false)
    if participants.nil? || participants > MAX_PARTICIPANTS || participants.negative?
      errors["participants_count"] = I18n.t("app.forms.invalid")
    end
    errors["announcement_title"] = I18n.t("app.visits.announcement_has_name") if title_names_person?(host)
    @recurrence, recurrence_errors = VisitRecurrence.parse(@recurrence_params, scheduled_at)
    errors.merge!(recurrence_errors)
    raise Invalid, errors if errors.any?

    @visit = Visit.new(site: site, visitor_type: type, host_user: host, scheduled_at: scheduled_at, created_by: @actor, status: "expected",
                       duration_min: @attributes["duration_min"].presence || 60, purpose: @attributes["purpose"].to_s.strip.first(500).presence,
                       participants_count: [ participants, @visitors.size, 1 ].max, recurrence: @recurrence,
                       recurrence_at: @recurrence ? scheduled_at : nil, announce: announce_for(type),
                       announcement_title: @attributes["announcement_title"].to_s.strip.first(150).presence,
                       announcement_audience: @attributes["announcement_audience"].to_s.strip.first(120).presence,
                       # VIS-12 : noms publiables seulement si l'option est active à la création (l'invitation l'annonce).
                       intranet_names: ActsAsTenant.current_tenant.intranet_visitor_names,
                       # ADM-13 : langue de la visite (repli des participations sans langue propre).
                       invitation_locale: VisitVisitor.supported_locale(@attributes["locale"]))
    self
  end

  def save!
    ActiveRecord::Base.transaction { persist! }
    self
  end

  private

  # Titre d'annonce intranet (Q-L2-13, G5 PC2) : refusé s'il reprend le prénom ou le nom d'un visiteur de la visite
  # ou de l'hôte (mots de 3 lettres au moins, comparés sans accents ni casse). Une aide, pas une garantie (prénom
  # court, diminutif, faute de frappe, personne absente de la visite : non détectés ; docs/installation.md) : la
  # consigne « aucun nom de personne » reste affichée au formulaire.
  def title_names_person?(host)
    title = @attributes["announcement_title"].to_s
    return false if title.blank?

    words = Visitor.normalize_name(title).split
    names = @visitors.flat_map { |v| [ v["first_name"], v["last_name"] ] } + [ host&.name, @host_person&.name ]
    names.compact.flat_map { |name| Visitor.normalize_name(name).split }.select { |w| w.length >= 3 }.intersect?(words)
  end

  # Annonce intranet (INT-05) : la case du formulaire, sinon le défaut du type de visiteur.
  def announce_for(type)
    return ActiveModel::Type::Boolean.new.cast(@attributes["announce"]) == true if @attributes.key?("announce")

    type&.announce_default == true
  end

  def parse_time(site)
    return nil if site.nil? || @attributes["scheduled_at"].blank?

    site.zone.parse(@attributes["scheduled_at"].to_s)
  rescue ArgumentError
    nil
  end

  # VIS-02 : l'hôte d'une visite créée par un utilisateur sans visits.create_any est toujours lui-même.
  def resolve_host(errors)
    login = @attributes["host"].to_s.strip.downcase
    return @actor if login.blank? || login == @actor.login.to_s.downcase
    # Assistant (NOT-05) : il prépare aussi pour les hôtes qui lui ont délégué, avec sa permission « own ».
    if @context.can?(Seuil::Permissions::VISITS_CREATE_OWN) && (delegator = User.where(id: @context.delegator_ids).find_by(login: login))
      return delegator
    end
    unless @context.can?(Seuil::Permissions::VISITS_CREATE_ANY)
      errors["host"] = I18n.t("app.forms.invalid")
      return nil
    end

    person = TenantDirectory.new(ActsAsTenant.current_tenant).person(login)
    if person
      # Hôte absent de users : projeté depuis l'annuaire seulement à l'enregistrement (save!), après autorisation.
      @host_person = person
      return User.find_by(login: person.login)
    end

    errors["host"] = I18n.t("app.forms.invalid")
    nil
  end

  def persist!
    @visit.host_user ||= User.find_by(login: @host_person.login) || Authentication::DirectorySync.new.upsert(@host_person)
    @visit.save!
    @visitors.each do |data|
      visitor = visitor_for(data)
      # ADM-13 : langue choisie pour CE visiteur, sinon celle donnée pour la visite (API), sinon celle mémorisée sur son
      # contact, sinon celle de l'entité ; gardée sur la participation (suivie par tous ses envois) et mémorisée sur le
      # contact pour la visite suivante.
      locale = VisitVisitor.supported_locale(data["locale"]) || @visit.invitation_locale ||
               VisitVisitor.supported_locale(visitor.locale) || ActsAsTenant.current_tenant.default_locale
      visitor.remember_locale!(locale)
      VisitVisitor.create!(visit: @visit, visitor: visitor, locale: locale) # accord SMS : donné par le visiteur lui-même (lien, kiosque)
    end
    Webhooks.emit_after_commit!("visit.created", @visit) # INT-08, avant celui de chaque occurrence
    @occurrences = @recurrence ? VisitRecurrence.extend!(@visit) : 0
    Seuil::Audit.record("visit.created", subject: @visit, after: { "visitors" => @visitors.size, "site" => @visit.site.public_id,
                                                                  "occurrences" => @occurrences + 1,
                                                                  "visitor_type" => @visit.visitor_type.key, "for_self" => @visit.host_user == @actor })
  end

  # Visiteur du carnet (identifiant public, VIS-10) ou saisi ; la saisie complète un profil du carnet de l'acteur.
  def visitor_for(data)
    if data["public_id"].present?
      visitor = VisitorPolicy::Scope.new(@context, Visitor).resolve.find_by(public_id: data["public_id"])
      raise ActiveRecord::RecordNotFound, "visiteur hors carnet" if visitor.nil?

      return visitor
    end
    owner = @context.can?(Seuil::Permissions::VISITS_CREATE_ANY) ? nil : @actor
    identity = data.slice("salutation", "first_name", "last_name", "company", "job_title", "email", "phone").transform_values { |v| v.to_s.strip.presence }
    # Rapprochement comme au kiosque (relecture b18, Visitor.match_in) : même nom ET même e-mail quand un e-mail est saisi,
    # sinon même nom ET même entreprise, SEULEMENT dans le carnet où la saisie serait rangée (partagé pour visits.create_any,
    # sinon le carnet personnel de l'auteur). Les carnets personnels des autres restent étanches (VIS-10, RGPD-02) : la
    # réception ne reprend jamais la fiche d'un hôte, elle en crée une partagée à côté (doublon « Ada », option (a) d'Axionyx
    # 07/12 08h31 ; spec/requests/app/visit_booking_books_spec.rb). Un profil existant est seulement complété, jamais écrasé.
    book = owner ? Visitor.listed.owned_by(owner) : Visitor.listed.shared
    existing = Visitor.match_in(book, identity)
    return Visitor.create!(identity.merge("owner_user_id" => owner&.id)) if existing.nil?

    existing.update!(identity.compact.select { |key, _| existing[key].blank? })
    existing
  end
end
