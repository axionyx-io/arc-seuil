# frozen_string_literal: true

require "json"
require_relative "database_check" # DatabaseCheck::MESSAGE_KEYS : liste fermée des causes montrées à l'écran

module Seuil
  module Installer
    # Étape 6 de l'assistant, en tâche de fond : configuration écrite, bases créées et schéma chargé par le compte de
    # migration (db:prepare, qui enchaîne seuil:roles:sync), première entité et administrateur (seuil:install, secrets
    # rendus sur un tube, jamais sur disque), puis marqueur `installed`. Chaque commande hérite de la sortie du
    # conteneur (journal) ; aucun secret n'y passe.
    class Runner
      STEPS = %i[configuration database administrator finish].freeze

      attr_reader :step, :status, :failed_step, :secrets, :failure_cause, :failure_detail

      # store : ConfigStore ; settings : réglages à écrire dans seuil.env ; install : slug, tenant_name, login,
      # admin_name ; command : appelable (env, argv, secrets_io) → true/false (remplacé dans les specs) ; lang : langue de
      # l'assistant, notée dans le marqueur pour la page d'attente de la porte.
      def initialize(store:, settings:, install:, command: method(:spawn_command), root: Dir.pwd, check: nil, lang: nil)
        @store = store
        @settings = settings
        @install = install
        @command = command
        @root = root
        @check = check
        @lang = lang
        @status = :pending
        @mutex = Mutex.new
      end

      def start
        @mutex.synchronize do
          return false unless @status == :pending

          @status = :running
        end
        @thread = Thread.new { run }
        true
      end

      def join = @thread&.join
      def running? = @status == :running
      def done? = @status == :done
      def failed? = @status == :failed

      # Les secrets de l'administrateur ne sont rendus qu'une fois, puis ne sont plus gardés par l'assistant (plus atteignables).
      def take_secrets!
        @mutex.synchronize { @secrets.tap { @secrets = nil } }
      end

      def run
        @store.with_lock do
          step!(:configuration) { @store.merge!(@settings) }
          step!(:database) do
            # Juste avant d'écrire en base : même contrôle que l'écran 2 (base vide, droits), jamais par-dessus des données.
            verdict = @check&.call
            if verdict && !verdict.ok?
              # Cause montrée à l'écran (Axionyx 12h32, décision (i) seule) : le statut CONNU de ce contrôle, clé d'une
              # liste fermée, jamais du texte d'un sous-processus ; un échec de db:prepare ou seuil:install n'en a pas.
              @failure_cause = verdict.message_key if DatabaseCheck::MESSAGE_KEYS.include?(verdict.message_key)
              @failure_detail = verdict.cause_key # cause connue (liste fermée DatabaseCheck::CAUSE_KEYS) ou nil
              raise Failed, "database_check_#{verdict.status}"
            end

            run!(%w[bin/rails db:prepare], { "SEUIL_DATABASE_ROLE" => "admin", "SEUIL_MIGRATION_FILE" => @store.migration_path })
          end
          step!(:administrator) { @secrets = run_install! }
          step!(:finish) { @store.mark_installed!(lang: @lang) }
          @status = :done
        end.then { |outcome| fail!(:configuration, "busy") if outcome == :busy }
      rescue Failed => e
        warn "[installer] étape #{@step} en échec : #{e.message}"
        @failed_step = @step
        @status = :failed
      rescue StandardError => e
        warn "[installer] étape #{@step} en échec : #{e.class}"
        @failed_step = @step
        @status = :failed
      end

      class Failed < StandardError; end

      private

      def step!(name)
        @step = name
        yield
      end

      def fail!(step, message)
        @step = step
        raise Failed, message
      end

      # Le fichier du compte de migration n'est donné qu'à db:prepare ; seuil:install tourne avec le compte applicatif.
      def base_env
        { "RAILS_ENV" => "production", "SEUIL_CONFIG_FILE" => @store.env_path, "SEUIL_MIGRATION_FILE" => nil }
      end

      def run!(argv, extra = {}, secrets_io: nil)
        ok = @command.call(base_env.merge(extra), argv, secrets_io)
        raise Failed, "#{argv.join(' ')} a échoué" unless ok
      end

      def run_install!
        reader, writer = IO.pipe
        env = { "SEUIL_INSTALL_SLUG" => @install[:slug], "SEUIL_INSTALL_LOGIN" => @install[:login],
                "SEUIL_INSTALL_ADMIN_NAME" => @install[:admin_name], "SEUIL_INSTALL_TENANT_NAME" => @install[:tenant_name],
                "SEUIL_INSTALL_SECRETS_FD" => "3" }
        collector = Thread.new { reader.read }
        begin
          run!(%w[bin/rails seuil:install], env, secrets_io: writer)
        ensure
          writer.close unless writer.closed?
        end
        data = JSON.parse(collector.value)
        raise Failed, "secrets de l'administrateur absents" unless data["password"].to_s.size >= 12

        data
      ensure
        reader&.close unless reader.nil? || reader.closed?
      end

      # Processus enfant : environnement de l'assistant + réglages, descripteur 3 = tube des secrets.
      def spawn_command(env, argv, secrets_io)
        options = { chdir: @root, in: File::NULL, out: $stdout, err: $stderr }
        options[3] = secrets_io if secrets_io
        pid = Process.spawn(env, *argv, options)
        _, status = Process.wait2(pid)
        status.success?
      end
    end
  end
end
