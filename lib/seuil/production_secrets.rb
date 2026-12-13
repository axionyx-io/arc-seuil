# frozen_string_literal: true

module Seuil
  # Secrets de PRODUCTION (revue review_0965ca79, traité en HIGH par Axionyx le 16/11 08h22) : démarrage refusé, avec
  # le nom de chaque variable en cause, si un secret du modèle .env.production.example est vide, resté à <A_REMPLIR>,
  # égal à sa valeur de .env.example (valeurs de développement publiées) ou trop court. Une clé de chiffrement connue de
  # tous laisserait les données au repos sans protection. Toute variable restée à <A_REMPLIR> ou generate-me est
  # refusée aussi (hôte, base, messagerie). Jamais la valeur d'un secret dans le message ni dans un journal.
  # Liste tenue à jour par spec/lib/seuil/production_secrets_spec.rb (tout secret du modèle doit y figurer).
  module ProductionSecrets
    MIN_LENGTH = 32
    PLACEHOLDERS = %w[<A_REMPLIR> generate-me].freeze
    # Obligatoires : jamais vides.
    REQUIRED = %w[SECRET_KEY_BASE ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY
                  ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT SEUIL_FILE_ENCRYPTION_KEY SEUIL_DATABASE_PASSWORD].freeze
    # Compte de migration (DDL, ADR-0006) : exigé seulement là où il sert, comme dans config/database.yml : tâches db:*
    # et rôle migrate de Kamal (SEUIL_DATABASE_ROLE=admin) ; web et jobs ne le reçoivent jamais (revue de f81e9cb4,
    # MEDIUM ; G5 Axionyx 08h27 : selon le rôle, d'après config/deploy.yml). Contrôlé partout où il est présent.
    REQUIRED_IN_DB_TASKS = %w[SEUIL_DATABASE_ADMIN_PASSWORD].freeze
    # Facultatifs : vides permis (sonde désactivée, relais sans authentification, annuaire non relié), contrôlés sinon.
    OPTIONAL = %w[SEUIL_OPS_TOKEN SMTP_PASSWORD LDAP_BIND_PASSWORD].freeze
    # Mots de passe d'un service EXTERNE que le client ne choisit pas (relais SMTP) : jamais refusés pour leur longueur
    # (arbitrage Axionyx du 09/12 19:25Z, voie manuelle et assistant) ; vides permis, valeur d'exemple refusée.
    EXTERNAL = %w[SMTP_PASSWORD].freeze
    SECRETS = (REQUIRED + REQUIRED_IN_DB_TASKS + OPTIONAL).freeze
    # Noms du modèle qui ressemblent à un secret sans en être un (classés ici, avec la raison, plutôt qu'ignorés).
    NOT_SECRETS = { "SEUIL_BACKUP_SIGNING_KEY" => "chemin du fichier de la clé de signature, hors du serveur par défaut" }.freeze
    DEV_TEMPLATE = File.expand_path("../../.env.example", __dir__)

    class Weak < StandardError; end

    module_function

    def guard!(env = ENV, production: Rails.env.production?, tasks: rake_tasks)
      return unless production
      # Construction de l'image seulement (SECRET_KEY_BASE_DUMMY pendant assets:precompile, sans secret) ; la variable
      # posée au service ne suspend jamais la garde (revue de f81e9cb4, LOW).
      return if env["SECRET_KEY_BASE_DUMMY"].present? && tasks.include?("assets:precompile")

      admin = env["SEUIL_DATABASE_ROLE"] == "admin" || tasks.any? { |task| task.start_with?("db:") }
      problems = problems(env, db_task: admin)
      return if problems.empty?

      raise Weak, "secrets refusés en production : #{problems.join(' ; ')}. Remplissez .env depuis .env.production.example " \
                  "avec des valeurs générées (openssl rand -hex 32), jamais celles de .env.example (docs/installation.md)."
    end

    def rake_tasks
      defined?(Rake.application) && Rake.application.respond_to?(:top_level_tasks) ? Rake.application.top_level_tasks.map(&:to_s) : []
    end

    # Texte de chaque sorte de problème (démarrage) : problems le tire d'issues, seule source des verdicts.
    MESSAGES = { placeholder: "non rempli", empty: "vide", example: "égal à la valeur de .env.example",
                 too_short: "trop court (#{MIN_LENGTH} caractères au moins)" }.freeze

    def problems(env, db_task: false)
      issues(env, db_task: db_task).map { |name, kind| "#{name} #{MESSAGES.fetch(kind)}" }
    end

    # Verdicts STRUCTURÉS (Axionyx 12h36, revue de code 11h36) : [[nom, :placeholder | :empty | :example | :too_short]], dans
    # l'ordre des messages de démarrage. L'assistant (écran 2) les lit sans analyser de texte.
    def issues(env, db_task: false)
      required = db_task ? REQUIRED + REQUIRED_IN_DB_TASKS : REQUIRED
      dev = dev_values
      left = env.select { |_, value| PLACEHOLDERS.include?(value.to_s.strip) }.keys.sort.map { |name| [ name, :placeholder ] }
      checked = SECRETS.filter_map do |name|
        value = env[name].to_s
        next if PLACEHOLDERS.include?(value.strip) # déjà nommé ci-dessus
        next [ name, :empty ] if value.empty? && required.include?(name)
        next if value.empty?
        next [ name, :example ] if filled?(dev[name]) && value == dev[name]
        next [ name, :too_short ] if value.length < MIN_LENGTH && !EXTERNAL.include?(name)
      end
      left + checked
    end

    # Équivalent EXACT de present? d'ActiveSupport pour une chaîne ou nil (String#blank? : /\A[[:space:]]*\z/, espaces
    # Unicode compris), sans ActiveSupport : l'assistant appelle problems hors Rails (essai d'installation en conteneurs du 10/12, Axionyx 12h32).
    def filled?(value) = !value.to_s.match?(/\A[[:space:]]*\z/)

    def dev_values
      return {} unless File.file?(DEV_TEMPLATE)

      File.readlines(DEV_TEMPLATE).filter_map do |line|
        next if line.lstrip.start_with?("#") || !line.include?("=")

        key, value = line.chomp.split("=", 2)
        [ key, value ] unless PLACEHOLDERS.include?(value)
      end.to_h
    end
  end
end
