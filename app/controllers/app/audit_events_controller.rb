# frozen_string_literal: true

module App
  # Journal d'audit de l'entité courante (ADM-10, SECU-06) : l'administrateur (audit.read_all) lit tout le journal de
  # l'entité, la sécurité (audit.read_own) ses propres actions (CDC §4.1). Filtres : compte, action (exacte ou
  # famille « watchlist. »), période (jours, fuseau de l'application) ; 50 lignes par page (numéro de page : jamais d'id séquentiel exposé). Export
  # CSV pour audit.read_all seulement (début et fin obligatoires, 12 mois civils au plus, 50 000 lignes, formules neutralisées, journalisé, débit
  # limité). Jamais le journal d'une autre entité : la portée de l'entité s'applique, et aucun filtre ne la lève.
  class AuditEventsController < BaseController
    PAGE = 50
    EXPORT_MAX_ROWS = 50_000

    after_action :verify_policy_scoped, only: :index

    # Année hors des bornes de la base (1000 à 9999) : 422 lisible, jamais une erreur 500 (audit neutre du 26/11).
    InvalidDate = Class.new(StandardError)
    DATE_YEARS = 1000..9999
    rescue_from(InvalidDate) { render json: { error: "invalid_date", details: [ t("audit_events.invalid_date") ] }, status: :unprocessable_content }

    def index
      authorize AuditEvent
      return export if request.format.csv?

      page = params[:page].to_i.clamp(1, 10_000)
      events = filtered(journal_scope).order(id: :desc).includes(:actor).offset((page - 1) * PAGE).limit(PAGE + 1).to_a
      shown = events.first(PAGE)
      render json: { events: shown.map { |e| event_json(e) }, more: events.size > PAGE, per_page: PAGE,
                     actions: Seuil::Audit::ACTIONS, exportable: policy(AuditEvent).export?, site_names: site_names(shown),
                     visitor_type_names: visitor_type_names(shown), **demo_restored }
    end

    # État de la chaîne d'empreintes de l'entité (seuil:audit:verify) : jamais le contenu, seulement le résultat.
    def verification
      authorize AuditEvent, :export?
      result = Seuil::Audit.verify(current_tenant)
      render json: { ok: result[:ok], count: result[:count], truncated: result[:truncated] }
    end

    private

    def export
      authorize AuditEvent, :export?
      scope = journal_scope
      from, to = period
      return render(json: { error: "period_too_long" }, status: :unprocessable_content) unless export_period_valid?(from, to)

      events = filtered(scope).order(:id).includes(:actor).limit(EXPORT_MAX_ROWS + 1).to_a
      return render(json: { error: "too_many_rows" }, status: :unprocessable_content) if events.size > EXPORT_MAX_ROWS

      # Heures du fuseau du site par défaut de l'entité, comme l'écran (audit neutre du 26/11 : CSV en UTC).
      zone = journal_zone
      # Date, compte, avant et après écrits comme l'écran, dans la langue de l'export (cadre d'Axionyx du 28/11).
      text = AuditDetailsText.new(I18n.locale, zone: zone, site_names: site_names(events), visitor_type_names: visitor_type_names(events))
      cells = events.map do |e|
        # Codes à leur place (traitements) ; action et objet LIBELLÉS en fin de ligne, dans la langue de l'utilisateur
        # (mêmes libellés que l'écran Journal, spec/requests/app/audit_export_labels_spec.rb).
        labels = key_labels(e)[:key_labels] || {}
        names = value_names(e)[:value_names] || {}
        [ text.stamp(e.occurred_at), text.actor(e.actor_label), e.action, e.subject_type, text.details(public_data(e.before_data), labels, names),
          text.details(public_data(e.after_data), labels, names), e.ip,
          I18n.t("audit_events.actions.#{e.action.tr('.', '_')}", default: e.action),
          e.subject_type && I18n.t("audit_events.subjects.#{e.subject_type.underscore.tr('/', '_')}", default: e.subject_type),
          # Horodatage pour les outils et l'auditeur (jugement d'Axionyx du 28/11, 20h16) : ISO 8601 avec le décalage,
          # heure du site, en DERNIÈRE colonne ; la colonne Date reste lisible.
          e.occurred_at.in_time_zone(zone).strftime("%FT%T%:z") ]
      end
      Seuil::Audit.record("export.created", subject: current_tenant, after: { "type" => "audit", "format" => "csv", "rows" => cells.size })
      response.headers["Cache-Control"] = "no-store"
      send_data SafeCsv.generate(I18n.t("exports.audit.headers"), cells),
                filename: "journal-#{Time.current.in_time_zone(zone).strftime('%Y%m%d-%H%M')}.csv", type: "text/csv; charset=utf-8", disposition: "attachment"
    end

    # Journal de l'entité et connexions de ses membres (CrossTenant::AuditTrail.journal), dans la portée de la politique :
    # tout pour audit.read_all, ses propres événements pour audit.read_own, rien sinon.
    # Tout le journal pour audit.read_all, ses propres événements sinon (audit.read_own), comme la politique, et jamais
    # selon le droit d'exporter (G5 Axionyx de 30f6dd5b, LOW).
    # Jeu de démonstration recalé (DemoDateShift) : le journal et les signatures, en ajout seul, gardent
    # leurs dates réelles ; l'écran le dit. Gel d'origine (premier recalage) et dernier recalage, lus au journal de
    # l'entité ; rien sans recalage.
    def demo_restored
      markers = AuditEvent.where(action: DemoDateShift::ACTION).order(:id)
      first, last = markers.first&.after_data, markers.last&.after_data
      first && last ? { demo_restored: { "from" => first["from"], "to" => last["to"] } } : {}
    end

    def journal_scope
      policy_scope(AuditEvent) # même règle que la politique (verify_policy_scoped) ; l'accès est déjà autorisé (index?)
      read_all = pundit_user.can?(Seuil::Permissions::AUDIT_READ_ALL)
      CrossTenant::AuditTrail.journal(current_tenant, actor: read_all ? nil : current_user)
    end

    def filtered(scope)
      scope = WatchlistVisibility.audit_scope(scope) unless WatchlistVisibility.allowed?(pundit_user)
      if params[:actor].present?
        actor = User.find_by(login: params[:actor].to_s.strip.downcase)
        scope = actor ? scope.where(actor: actor) : scope.none
      end
      action = params[:action_name].to_s
      # Copies automatiques masquées par défaut ; affichées sur demande, ou quand on filtre sur leur action.
      scope = scope.where.not(action: AuditEvent::AUTOMATIC_ACTIONS) unless params[:automatic] == "1" || AuditEvent::AUTOMATIC_ACTIONS.include?(action)
      if action.present?
        scope = action.end_with?(".") ? scope.where("action LIKE ?", "#{AuditEvent.sanitize_sql_like(action)}%") : scope.where(action: action)
      end
      from, to = period
      scope = scope.where(occurred_at: from...) if from
      scope = scope.where(occurred_at: ...to) if to
      scope
    end

    # Fuseau des jours et des heures du Journal : celui du site par défaut de l'entité (comme l'écran), UTC sans site.
    def journal_zone
      @journal_zone ||= default_site(current_tenant.sites.to_a)&.zone || Time.zone
    end

    # Dates de début et de fin (incluse) en jours DU FUSEAU DE L'ENTITÉ (contrôle final d'Axionyx du 28/11 : en UTC,
    # entre minuit et 01:00 à Zurich, « aujourd'hui » était vide) : 00:00 local → minuit local du lendemain, en UTC pour
    # la requête ; nil si absentes ou illisibles.
    def period
      @period ||= [ day(params[:from]), day(params[:to])&.+(1.day) ]
    end

    # Export : début ET fin obligatoires, 12 mois civils au plus (G5 PC1, LOW : fin absente → 500, 366 j ≠ 12 mois).
    def export_period_valid?(from, to)
      from.present? && to.present? && to > from && to <= from.advance(months: 12) + 1.day
    end

    def day(value)
      return if value.blank?

      date = Date.iso8601(value.to_s)
      raise InvalidDate unless DATE_YEARS.cover?(date.year)

      date.in_time_zone(journal_zone)
    rescue Date::Error
      nil
    end

    # Noms des sites DE L'ENTITÉ cités dans la page (tour du CDC du 28/11, lot B, B4 : « Site : <identifiant interne> » à
    # l'écran). L'écran remplace l'identifiant par le nom ; un site d'une autre entité n'est jamais nommé (l'écran omet
    # alors l'identifiant). Le journal stocké et l'export CSV restent inchangés.
    def site_names(events)
      values = events.flat_map { |e| [ e.before_data, e.after_data ] }.compact.flat_map(&:values).grep(String).uniq
      return {} if values.empty?

      current_tenant.sites.where(public_id: values).pluck(:public_id, :name).to_h
    end

    # Noms des types de visiteur de l'entité cités (« visitor_type » : leur clé), dans la langue de l'écran (B4).
    def visitor_type_names(events)
      keys = events.flat_map { |e| [ e.before_data, e.after_data ] }.compact.filter_map { |data| data["visitor_type"] }.grep(String).uniq
      return {} if keys.empty?

      VisitorType.where(key: keys).to_h { |type| [ type.key, type.name ] }
    end

    def event_json(event)
      { occurred_at: event.occurred_at.iso8601, actor: event.actor_label, action: event.action,
        subject_type: event.subject_type, before: public_data(event.before_data), after: public_data(event.after_data),
        **key_labels(event), **value_names(event) }
    end

    def public_data(data) = (@public_data ||= AuditPublicData.new(current_tenant)).call(data)

    # Clés propres à l'entité citées comme VALEUR (rôle personnalisé, demande de document, point de rassemblement d'un
    # pointage, tâche « t0 ») : nommées dans la langue de l'écran, jamais la clé brute (garde systémique du Journal,
    # contrôle d'Axionyx du 28/11, 19h48). Le journal stocké garde la clé ; l'export utilise les mêmes noms.
    def value_names(event)
      data = [ event.before_data, event.after_data ].select { |d| d.is_a?(Hash) }
      codes = ->(key) { data.flat_map { |d| Array(d[key]) }.grep(String).uniq }
      names = {}
      roles = codes.call("role")
      names["role"] = Role.where(key: roles, tenant_id: [ nil, current_tenant.id ]).to_h { |role| [ role.key, role.name ] } if roles.any?
      requests = codes.call("request") | codes.call("documents")
      if requests.any? && (labels = document_request_names(event))
        names["request"] = names["documents"] = labels.slice(*requests)
      end
      points = codes.call("point")
      if points.any? && event.subject_type == "Site" && (site = current_tenant.sites.find_by(id: event.subject_id))
        names["point"] = points.to_h { |key| [ key, site.assembly_point_name(key) ] }.compact
      end
      tasks = codes.call("task")
      names["task"] = task_names(event, tasks) if tasks.any?
      names.compact_blank!
      names.empty? ? {} : { value_names: names }
    end

    def event_visit(event)
      event.subject_type == "Visit" ? Visit.find_by(id: event.subject_id) : nil
    end

    def document_request_names(event)
      visit = event_visit(event)
      return unless visit&.visitor_type

      Array(visit.visitor_type.document_requests).to_h { |r| [ r["key"], TaskList.label(r["label_i18n"], I18n.locale) ] }
    end

    # Tâche désignée par son rang (« t0 ») : libellé de la tâche de ce rang dans la liste de la visite (TaskList, copiée
    # du modèle du type, la même pour chaque visiteur).
    def task_names(event, tasks)
      visit = event_visit(event)
      return {} unless visit

      list = visit.tasks.order(:id).group_by(&:visitor_id).values.first || []
      tasks.filter_map do |code|
        task = list[code.delete_prefix("t").to_i] if code.match?(/\At\d+\z/)
        [ code, TaskList.label(task.label_i18n, I18n.locale) ] if task
      end.to_h
    end

    # Clé d'un champ de formulaire ou d'un type de visiteur citée par l'évènement (« key », « from ») : nommée dans la
    # langue de l'écran (libellé du champ intégré ou du champ de l'entité, nom du type), jamais « first_name » brut
    # (robot zéro plantage du 28/11). Le journal stocké et l'export restent inchangés.
    def key_labels(event)
      family = event.action.split(".").first
      return point_labels(event) if family == "evacuation"
      return {} unless %w[form_field visitor_type].include?(family)

      keys = [ event.before_data, event.after_data ].compact.flat_map { |data| data.values_at("key", "from") }.grep(String).uniq
      labels = keys.filter_map do |key|
        label = family == "form_field" ? form_field_label(key) : VisitorType.order(id: :desc).find_by(key: key)&.name
        [ key, label ] if label.present?
      end
      labels.empty? ? {} : { key_labels: labels.to_h }
    end

    # Rapport d'évacuation : points de rassemblement par leur nom (jamais « parvis » ni la clé vide d'un pointage sans point).
    def point_labels(event)
      points = event.after_data.is_a?(Hash) ? event.after_data.dig("report", "points") : nil
      return {} unless points.is_a?(Hash) && event.subject_type == "Site"

      site = current_tenant.sites.find_by(id: event.subject_id)
      labels = points.keys.to_h { |key| [ key, key.present? && site ? site.assembly_point_name(key) : t("audit_events.no_point") ] }
      { key_labels: labels.compact }
    end

    def form_field_label(key)
      standard = FormField::STANDARD.dig(key, :label_i18n)
      return standard[I18n.locale.to_s] || standard["fr"] if standard

      FormField.find_by(key: key)&.label
    end
  end
end
