# frozen_string_literal: true

module Seuil
  # Catalogue de ce que le journal d'audit peut afficher : toutes les actions de Seuil::Audit,
  # tous les types d'objet possibles (modèles), et les champs et valeurs littérales écrits par chaque appel
  # Seuil::Audit.record du code (avec les valeurs énumérées des champs dynamiques connus). Écrit dans
  # app/frontend/app/audit_catalog.json par `bin/rails seuil:audit_catalog` ; spec/lib/seuil/audit_catalog_spec.rb en
  # vérifie la fraîcheur ; app/frontend/app/views/AuditLogCatalog.spec.ts vérifie que l'écran Journal en nomme chaque
  # élément en FR, DE et EN. Outil de développement : jamais appelé par une requête.
  module AuditCatalog
    PATH = "app/frontend/app/audit_catalog.json"
    # Champs dont la valeur vient d'une énumération du code (les littéraux sont relevés dans les appels).
    ENUMERATED = {
      "data_type" => -> { RetentionRule::DEFAULTS.keys },
      "kind" => -> { Policy::KINDS + InboundInvitation::KINDS + WatchlistEntry::KINDS + Task::KINDS },
      "match" => -> { WatchlistAlert::MATCH_KINDS },
      # Finalités des liens visiteur : passées par variable (visit_link.issued / .shown, fusion du lot C), donc
      # plus relevées comme littéraux ; sans elles, le Journal afficherait « sign », « sms »… en clair (régression constatée).
      "purpose" => -> { VisitLink::PURPOSES },
      # Écrans des lectures inter-entités : passés en argument (CrossTenant::ReadJournal), jamais littéraux dans l'appel.
      "scope" => -> { CrossTenant::ReadJournal::SCOPES },
      # Passés par variable (constat du robot zéro plantage, fusion du lot C) : motif et connecteur d'un badge désactivé,
      # domaine d'une panne simulée de démonstration.
      # Raison d'un envoi d'évacuation sans destinataire (CrossTenant::Emergency.sms_none_reason, passée par variable) ;
      # erreurs d'un connecteur relevées par leur classe (« reason » => e.class.name.demodulize : WifiCredentialJob,
      # ArrivalRecorder) : toutes les exceptions de Seuil::Adapters (relecture du geste réel du 28/11 : « Error » brut) ;
      # motifs d'échec de connexion (Authentication::Outcomes::FAILURE_REASONS, dont account_locked).
      "reason" => -> { (KioskPublication::CANCEL_REASONS + KioskPublication::INITIAL_REASONS + Badge::REVOKE_REASONS + CrossTenant::Emergency::SMS_NONE_REASONS + AuditCatalog.adapter_errors + Authentication::Outcomes::FAILURE_REASONS).uniq },
      # Connecteurs : tous ceux de TOUS les domaines (Seuil::Adapters), dans chacune de leurs formes (Describable#label :
      # nom, « -simulator », « -unverified ») ; passés par variable (adapter.label), jamais littéraux (contrôle du 28/11 :
      # « daily_passphrase » brut).
      "adapter" => -> { (AuditCatalog.adapter_labels + %w[fake none exos exos-simulator exos-unverified]).uniq },
      "domain" => -> { DemoOutage::DOMAINS },
      # Déclencheur d'un badge, d'une synchronisation de l'annuaire ou d'un contrôle de surveillance (passé par variable).
      "trigger" => -> { %w[arrival auto manual schedule visit] },
      # Geste du lien visiteur (visit_link.shown, visits_controller#visitor_link) : passé par variable.
      "mode" => -> { %w[copy open] },
      # Compteurs de limite effacés par seuil:recette:unlock (rate_limit.reset), passés par variable.
      "counters" => -> { %w[account address account_and_address all] },
      # Remise d'un accès Wi-Fi (record.delivery, passé par variable) : geste réel du 28/11, « Envoi : email » brut.
      "delivery" => -> { WifiCredential::DELIVERIES },
      # Éléments de tableaux résolus par la clé du tableau (garde systémique du Journal, contrôle d'Axionyx du 28/11).
      "scopes" => -> { ApiToken::SCOPES },
      "skipped_screens" => -> { VisitorType::RULE_SCREENS },
      # Statut d'une visite passé par variable (visit.updated : « pending_approval » brut, garde du 28/11).
      "status" => -> { Visit::STATUSES },
      # Passés par variable (geste réel du 28/11, 19h48) : règlement d'une arrivée au poste (DeskCheckIn#policy_audit :
      # :paper, :signature) et format d'un export (request.format : rapport d'évacuation affiché ou téléchargé).
      "policy" => -> { %w[paper signature] },
      "format" => -> { %w[csv json pdf] },
      # Publication de la tablette (V2-18) : passée par variable (KioskPublication#audit). Les autres origines (desk,
      # kiosk) restent relevées comme littéraux.
      "origin" => -> { KioskPublication::ORIGINS }
    }.freeze
    # Modèles dont les noms de champs modifiés sont journalisés (« fields » : saved_changes, réglages comparés) ;
    # SiteSettings et les ressources du thème en plus (robot zéro plantage du 28/11, Journal).
    CHANGED_MODELS = -> { [ VisitorType, FormField, Site, SiteTenant, Kiosk, WatchlistEntry, WebhookEndpoint, Tenant, EmailTemplate, NotificationPreference ] }
    TECHNICAL_COLUMNS = %w[id tenant_id site_id public_id created_at updated_at lock_version].freeze

    module_function

    def build(root = Rails.root)
      Rails.application.eager_load!
      fields = Set.new
      values = Hash.new { |h, k| h[k] = Set.new }
      actors = Set.new
      listed = Set.new
      Dir[root.join("{app,lib}/**/*.rb")].sort.each do |file|
        source = File.read(file)
        # Acteur technique passé hors de l'appel (VisitorLinks.issue!(…, actor: "mailer"), Current.actor = "…") : contrôle
        # du 28/11, « mailer » brut. Tout littéral d'acteur du code, pas seulement ceux d'un Audit.record.
        source.scan(/\bactor:\s*"([a-z][a-z0-9_]*)"/) { |(actor)| actors << actor }
        source.scan(/Current\.actor\s*=\s*"([a-z][a-z0-9_]*)"/) { |(actor)| actors << actor }
        each_call(source) do |call|
          call.scan(/"(\w+)" =>/) { |(key)| fields << key }
          call.scan(/"(\w+)" => "([a-z][a-z0-9_]*)"/) { |key, value| values[key] << value }
          # Hash construit HORS de l'appel (after: after, counts.merge(…), audit_state…) : clés relevées dans la méthode qui
          # l'appelle et dans les constructeurs connus (BUILT_ELSEWHERE) ; sinon le Journal affichait « People », « Safe ».
          if call.match?(/\b(?:after|before):\s*(?!\{|nil\b)/) || call.match?(/" => [a-z@][\w.]*\.(?:report|audit_state)\b/)
            method_keys(source, call).each { |key| fields << key }
          end
          call.scan(/"fields" => \[ ([^\]]*) \]/) { |(list)| list.scan(/"([a-z][a-z0-9_]*)"/) { |(name)| listed << name } }
        end
      end
      ENUMERATED.each { |key, list| values[key].merge(list.call) if fields.include?(key) }
      { "actions" => Seuil::Audit::ACTIONS.sort,
        "subject_types" => ApplicationRecord.descendants.reject(&:abstract_class?).map(&:name).sort,
        "fields" => fields.to_a.sort,
        "changed_fields" => changed_fields(listed),
        "actors" => actors.to_a.sort,
        "templates" => templates,
        "values" => values.keys.sort.to_h { |key| [ key, values[key].to_a.sort ] } }
    end

    # Noms de champs que peut citer une liste « fields » : colonnes des modèles journalisés, réglages du site, ressources
    # du thème et noms écrits en toutes lettres dans un appel.
    def changed_fields(listed)
      columns = CHANGED_MODELS.call.flat_map(&:column_names) - TECHNICAL_COLUMNS
      (columns + SiteSettings.attribute_names + SiteTenant::THEME_ASSETS.keys.map(&:to_s) + listed.to_a).uniq.sort
    end

    # Gabarits d'envoi cités par le journal (« template ») : e-mails de Notifier::MAILERS, SMS et Teams.
    def templates
      mails = Notifier::MAILERS.flat_map { |mailer, actions| actions.map { |action| "#{mailer.underscore}.#{action}" } }
      (mails + SmsText::TEMPLATES + TeamsText::TEMPLATES).sort
    end

    # Clés d'un hash construit ailleurs que dans l'appel : la méthode qui contient l'appel (affectations et merge), et les
    # constructeurs nommés par l'appel (rapport d'évacuation, audit_state des modèles).
    BUILT_ELSEWHERE = {
      "report" => "app/models/cross_tenant/emergency.rb",
      "audit_state" => "app/models/**/*.rb"
    }.freeze

    def method_keys(source, call)
      start = source.index(call)
      head = source[0...start]
      def_at = head.rindex(/^\s*def /) || 0
      indent = head[def_at..][/\A\s*/].delete("\n")
      stop = source.index(/^#{indent}end\b/, start) || source.size
      body = source[def_at...stop]
      keys = string_keys(body)
      # Compteur d'instance rempli dans d'AUTRES méthodes (RetentionPurge : @counts["invitations"] += …) : contrôle du 28/11,
      # « Kiosk remote sessions » non traduit.
      call.scan(/@(\w+)/).flatten.uniq.each { |ivar| keys.concat(source.scan(/@#{ivar}\["([a-z][a-z0-9_]*)"\]/).flatten) }
      BUILT_ELSEWHERE.each do |name, glob|
        next unless call.match?(/\.#{name}\b/) || body.match?(/\b#{name}\b/)

        Dir[Rails.root.join(glob)].each { |file| keys.concat(builder_keys(File.read(file), name)) }
      end
      keys.uniq
    end

    def string_keys(text)
      text.scan(/"([a-z][a-z0-9_]*)"\s*=>/).flatten + text.scan(/\["([a-z][a-z0-9_]*)"\]\s*=/).flatten +
        text.scan(/\.merge\(([^)]*)\)/).flatten.flat_map { |args| args.scan(/\b([a-z][a-z0-9_]*):\s/).flatten }
    end

    # Clés du hash que construit `name` : `name = { … }` (rapport) ou `def name … end` (audit_state).
    def builder_keys(source, name)
      literal = source[/\b#{name} = \{.*?\}\n/m]
      body = source[/def #{name}\b.*?\n\s*end\n/m]
      string_keys([ literal, body ].compact.join("\n"))
    end

    def adapter_errors
      ObjectSpace.each_object(Class).select { |klass| klass < Exception && klass.name.to_s.start_with?("Seuil::Adapters") }
                 .map { |klass| klass.name.demodulize }.uniq.sort
    end

    # Formes possibles du libellé de chaque connecteur (Describable#label), pour tous les domaines.
    def adapter_labels
      Seuil::Adapters::DOMAINS.flat_map do |domain|
        namespace = Seuil::Adapters.const_get(domain.to_s.camelize)
        namespace.constants.map { |name| namespace.const_get(name) }
                 .select { |klass| klass.is_a?(Class) && klass.include?(Seuil::Adapters::Describable) && klass.name.demodulize != "Base" }
                 .flat_map do |klass|
                   base = klass.const_defined?(:NAME, false) ? klass::NAME : klass.name.demodulize.underscore
                   base == "fake" ? [ base ] : [ base, "#{base}-simulator", "#{base}-unverified" ]
                 end
      end.uniq.sort
    end

    def json(root = Rails.root) = "#{JSON.pretty_generate(build(root))}\n"

    # Texte de chaque appel `Audit.record(…)`, parenthèses équilibrées.
    def each_call(source)
      source.scan(/Audit\.record\(/) do
        start = Regexp.last_match.begin(0)
        depth = 0
        stop = (start...source.size).find do |i|
          depth += 1 if source[i] == "("
          depth -= 1 if source[i] == ")"
          depth.zero? && source[i] == ")"
        end
        yield source[start..(stop || source.size)]
      end
    end
  end
end
