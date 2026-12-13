# frozen_string_literal: true

module Seuil
  # Mot de passe hors de la ligne de commande de mysql et mysqldump (V2-21, SECU-05 ; constat LOW du 10/12,
  # Axionyx 15h04). Rails 8.1 construit les arguments de structure_load et structure_dump par
  # adapter_class.cli_args(configuration_hash), qui y met « --password=<mot de passe du compte de migration> » :
  # visible dans /proc/<pid>/cmdline et `ps` pendant le chargement de db/structure.sql. Ce module, PRÉPENDU à
  # ActiveRecord::Tasks::MySQLDatabaseTasks (aucune méthode de Rails recopiée) :
  #   - retire « --password=… » des arguments rendus par prepare_command_options (super) ;
  #   - pose MYSQL_PWD, que lit le client Oracle, le temps de structure_load / structure_dump (super), puis remet
  #     l'environnement du processus dans son état antérieur (valeur précédente ou absence).
  # Installé par lib/tasks/mysql_cli_password.rake (tâches rake seulement). Garde de version (guard!) : si ce que le
  # module suppose de Rails ne tient plus (méthode privée, signatures, « --password= » encore produit par cli_args),
  # erreur hors production ; en production, message sur la sortie d'erreur et module NON installé (install!).
  module MysqlCliPassword
    PASSWORD_ARG = "--password="
    ENV_KEY = "MYSQL_PWD"
    TARGET_SIGNATURES = {
      structure_load: [ [ :req, :filename ], [ :req, :extra_flags ] ],
      structure_dump: [ [ :req, :filename ], [ :req, :extra_flags ] ]
    }.freeze

    class IncompatibleRails < StandardError; end

    # L'adaptateur de l'application (config/database.yml : mysql2) ; cli_args est celui d'AbstractMysqlAdapter.
    # tasks et adapter : nil = classes de Rails, résolues ICI (une constante ou un fichier retiré par une montée de Rails
    # devient un problème de garde, pas une exception qui traverse install!).
    def self.guard!(tasks = nil, adapter = nil)
      problems = []
      begin
        tasks ||= ActiveRecord::Tasks::MySQLDatabaseTasks
        adapter ||= mysql2_adapter
        problems << "prepare_command_options n'est plus une méthode privée" unless tasks.private_method_defined?(:prepare_command_options, false)
        problems << "configuration_hash absente" unless tasks.private_method_defined?(:configuration_hash)
        TARGET_SIGNATURES.each do |name, params|
          actual = tasks.method_defined?(name, false) ? tasks.instance_method(name).parameters : :absente
          problems << "#{name} : signature #{actual.inspect} (attendue #{params.inspect})" unless actual == params
        end
        probe = adapter.cli_args({ password: "sonde", username: "u" })
        problems << "cli_args ne produit plus « --password= » (#{probe.inspect})" unless probe.include?("#{PASSWORD_ARG}sonde")
      rescue StandardError, LoadError => e # LoadError n'est pas une StandardError
        problems << "sonde impossible : #{e.class} : #{e.message}"
      end
      raise IncompatibleRails, "Seuil::MysqlCliPassword à relire pour Rails #{ActiveRecord.version} : #{problems.join(' ; ')}" if problems.any?

      true
    end

    def self.mysql2_adapter
      require "active_record/connection_adapters/mysql2_adapter"
      ActiveRecord::ConnectionAdapters::Mysql2Adapter
    end

    # Hors production, une garde en échec lève l'erreur (CI, développement : le module est à relire). En production,
    # elle n'arrête pas db:prepare (enjeu LOW, revue de code 14h22) : message fort sur la sortie d'erreur et pas de prepend
    # (comportement de Rails : « --password= »). Rend true si le module est en place, false sinon. Toute erreur de la
    # garde ou du prepend est traitée ainsi (revue de code 14h26), pas seulement IncompatibleRails.
    def self.install!(tasks = nil, adapter = nil, production: Rails.env.production?, err: $stderr)
      tasks ||= ActiveRecord::Tasks::MySQLDatabaseTasks
      return true if tasks.ancestors.take_while { |mod| mod != tasks }.include?(self) # déjà prépendu à CETTE classe

      guard!(tasks, adapter)
      tasks.prepend(self)
      true
    rescue StandardError, LoadError => e
      raise unless production

      err.puts "ATTENTION : Seuil::MysqlCliPassword NON installé (#{e.class} : #{e.message}) : mysql et mysqldump reçoivent " \
               "le mot de passe en ligne de commande (« --password= ») ; module à relire."
      false
    end

    def structure_dump(filename, extra_flags)
      with_password_env { super }
    end

    def structure_load(filename, extra_flags)
      with_password_env { super }
    end

    private
      def prepare_command_options
        super.reject { |arg| arg.start_with?(PASSWORD_ARG) }
      end

      def with_password_env
        had = ENV.key?(ENV_KEY)
        previous = ENV.fetch(ENV_KEY, nil)
        password = configuration_hash[:password].to_s
        ENV[ENV_KEY] = password unless password.empty?
        yield
      ensure
        had ? ENV[ENV_KEY] = previous : ENV.delete(ENV_KEY)
      end
  end
end
