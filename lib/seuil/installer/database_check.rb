# frozen_string_literal: true

require_relative "forms" # Forms::SYSTEM_CA (options TLS, G5 FINAL M2) : chargé ici, jamais supposé

module Seuil
  module Installer
    # « Tester la connexion » de l'assistant (écran 2) et contrôle repris juste avant l'installation. Rend un résultat
    # classé, jamais le texte brut du serveur MySQL (qui peut contenir l'hôte interne ou le nom du compte).
    #   ok             tout est prêt
    #   unreachable    serveur injoignable (hôte, port, réseau, délai de 5 s) ; retry? vrai si « pas encore prêt »
    #   not_ready      (posé par l'assistant) toujours pas prêt après 30 s de réessais
    #   tls            2026 : TLS refusé par le serveur, ou certificat non reconnu par l'autorité choisie
    #   insecure       3159 : le serveur exige TLS et « Désactivé » est choisi
    #   denied         un des deux comptes est refusé (lequel : :app ou :admin)
    #   version        MySQL antérieur à 8.0
    #   app_ddl        le compte applicatif a des droits de structure (DROP, ALTER, TRIGGER, CREATE, ALL) : ADR-0006
    #   admin_no_ddl   le compte de migration ne peut pas créer les bases
    #   binlog_triggers journal binaire actif, log_bin_trust_function_creators=0 et compte de migration sans SUPER global :
    #                  les triggers du journal d'audit seraient refusés (ERROR 1419) ; lot du 11/12, item 15
    #   not_empty      une des quatre bases contient déjà des tables (installation existante ou interrompue)
    class DatabaseCheck
      Result = Struct.new(:status, :account, :detail, :code, :retryable, :cause, keyword_init: true) do
        def ok? = status == :ok
        def retry? = retryable == true
        # Clé du message database.status.<clé> : SOURCE UNIQUE pour l'écran 2 et la page de suivi (cause d'un échec).
        def message_key = status == :denied ? "denied_#{account}" : status.to_s
        # Cause CONNUE d'un serveur injoignable (ou toujours pas prêt) : clé database.cause.<clé>, liste fermée ; nil =
        # cause inconnue, seul le message générique est montré. Jamais le texte du serveur (lot du 11/12, item 9).
        def cause_key = (cause.to_s if %i[unreachable not_ready].include?(status) && CAUSE_KEYS.include?(cause.to_s))
      end
      # Toutes les clés que message_key peut rendre pour un verdict non « ok » ; liste FERMÉE (spec : = database.status.*).
      MESSAGE_KEYS = %w[unreachable tls insecure not_ready denied_app denied_admin version app_ddl admin_no_ddl binlog_triggers not_empty].freeze
      # Causes connues d'un échec de connexion (écran 2, page de suivi) ; les refus d'identifiants (denied_*), TLS refusé
      # (tls) et TLS exigé (insecure) ont déjà leur message de statut.
      CAUSE_KEYS = %w[unknown_host refused network timeout unknown_database].freeze
      # Code système du client (« … (110) » en fin de message de 2002/2003, « system error: 110 » pour 2013 ; lu, jamais
      # affiché), mesuré le 11/12 avec MariaDB Connector/C 3.3.20 : 111 refusée, 110 délai dépassé. 115 (EINPROGRESS)
      # = TOUT échec de la connexion non bloquante (port fermé, hôte injoignable, pare-feu qui rejette ; Axionyx
      # 06h10) : la vraie cause est lue par une sonde TCP courte vers le même hôte et le même port (probe_cause).
      ECONNREFUSED = 111
      ETIMEDOUT = 110
      EINPROGRESS = 115
      UNREACHABLE_ERRNO = [ 101, 113 ].freeze # ENETUNREACH, EHOSTUNREACH (multicast : 101, mesuré par revue de code)

      SUFFIXES = [ "", "_cache", "_queue", "_cable" ].freeze
      UNREACHABLE = [ 2002, 2003, 2005, 2006, 2013, 2026 ].freeze
      DENIED = [ 1044, 1045, 1698, 1251 ].freeze
      # Serveur « pas encore prêt » (MySQL qui démarre, port pas encore ouvert, poignée de main coupée, délai) : l'assistant
      # réessaie. PAS 2005 (hôte inconnu) ni les refus d'identifiants : échec aussitôt.
      RETRYABLE = [ 2002, 2003, 2006, 2013 ].freeze
      # Sans numéro d'erreur : réessayé seulement pour un DÉLAI (Mysql2::Error::TimeoutError, ConnectTimeoutError,
      # Timeout::Error, Errno::ETIMEDOUT) ; toute autre exception (programmation, encodage…) échoue aussitôt (revue de code 09h00).
      TIMEOUT_ERROR = /Timeout|ETIMEDOUT/
      DDL = /\b(ALL PRIVILEGES|DROP|ALTER|TRIGGER|CREATE|INDEX|REFERENCES|SUPER)\b/

      # settings : host, port, name, app_user, app_password, admin_user, admin_password
      # probe : appelable (host, port, timeout) → cause ; remplacé dans les specs.
      def initialize(settings, client_class: nil, timeout: 5, probe: nil)
        @s = settings.transform_keys(&:to_sym)
        @client_class = client_class
        @timeout = timeout
        @probe = probe || method(:probe_cause)
      end

      def call
        admin = connect(:admin) or return @failure
        app = connect(:app) or return @failure
        return result(:version, detail: version_of(admin)) unless version_ok?(version_of(admin))
        return result(:app_ddl) if grants(app).any? { |grant| grant.match?(DDL) && !grant.start_with?("GRANT USAGE") }
        return result(:admin_no_ddl) unless grants(admin).any? { |grant| grant.match?(/\b(ALL PRIVILEGES|CREATE)\b/) }
        return result(:binlog_triggers) if binlog_blocks_triggers?(admin)
        return result(:not_empty) if table_count(admin).positive?

        result(:ok)
      ensure
        [ admin, app ].each { |client| client&.close rescue nil } # rubocop:disable Style/RescueModifier
      end

      def self.databases(name) = SUFFIXES.map { |suffix| "#{name}#{suffix}" }

      private

      def client_class
        @client_class ||= begin
          require "mysql2"
          Mysql2::Client
        end
      end

      def connect(account)
        client_class.new(host: @s[:host], port: @s[:port].to_i, username: @s[:"#{account}_user"],
                         password: @s[:"#{account}_password"], connect_timeout: @timeout, read_timeout: @timeout * 2,
                         write_timeout: @timeout * 2, **tls_options)
      rescue StandardError => e
        code = e.respond_to?(:error_number) ? e.error_number.to_i : 0
        # Défaut de code (NameError, option refusée…) : statut inchangé (« injoignable »), mais la CLASSE au journal, sans
        # message ni valeur (revue de code 10h43 (e)).
        warn "[installer] test de connexion : exception #{e.class}" unless e.class.name.to_s.start_with?("Mysql2::")
        # 2026 : erreur TLS (serveur sans TLS alors qu'il est exigé, certificat non reconnu) : statut à part, jamais
        # « injoignable » ni réessayé (G5 FINAL M2).
        cause = cause_of(e, code)
        @failure = if DENIED.include?(code) then result(:denied, account: account, code: code)
        elsif code == 2026 then result(:tls, code: code)
        # 3159 (ER_SECURE_TRANSPORT_REQUIRED) : « Désactivé » contre un serveur qui exige TLS : message clair, non réessayé.
        elsif code == 3159 then result(:insecure, code: code)
        elsif UNREACHABLE.include?(code) || code.zero?
          result(:unreachable, code: code, cause: cause, retryable: RETRYABLE.include?(code) || (code.zero? && timeout?(e)))
        else result(:unreachable, detail: "MySQL #{code}", code: code, cause: cause)
        end
        nil
      end

      def timeout?(error) = error.class.ancestors.any? { |c| c.name.to_s.match?(TIMEOUT_ERROR) }

      # Cause connue, par numéro d'erreur MySQL (et code système pour 2002/2003) ; nil sinon (message générique).
      def cause_of(error, code)
        case code
        when 2005 then "unknown_host"
        when 1049 then "unknown_database"
        when 2002, 2003
          case error.message.to_s[/\((\d+)\)\s*\z/, 1].to_i
          when ECONNREFUSED then "refused"
          when ETIMEDOUT then "timeout"
          when *UNREACHABLE_ERRNO then "network"
          when EINPROGRESS then @probe.call(@s[:host].to_s, @s[:port].to_i, @timeout)
          end
        # 2013 : connexion ouverte puis perdue ; « system error: 110 » = le serveur ne répond pas (revue de code 06h10, mineur).
        when 2013 then "timeout" if error.message.to_s[/system error: (\d+)/, 1].to_i == ETIMEDOUT
        when 0 then "timeout" if timeout?(error)
        end
      end

      # Sonde TCP du même hôte et du même port, délai borné (celui du test) : seule l'erreur du système est lue. Port
      # fermé → refusée ; hôte ou réseau injoignable (pare-feu qui rejette compris) → réseau ; délai → délai dépassé ;
      # connexion réussie ou autre erreur → cause inconnue (message générique). Jamais d'exception.
      def probe_cause(host, port, timeout)
        require "socket"
        Socket.tcp(host, port, connect_timeout: timeout).close
        nil
      rescue Errno::ECONNREFUSED then "refused"
      rescue Errno::EHOSTUNREACH, Errno::ENETUNREACH then "network"
      rescue Errno::ETIMEDOUT, IO::TimeoutError then "timeout"
      rescue StandardError
        nil
      end

      # Mêmes options que config/database.yml (G5 FINAL M2). Sans mode (MySQL fourni, ou « désactivé ») : aucune option
      # (mesuré : Mysql2 lié à MariaDB Connector/C 3.3 ne chiffre pas sans ssl_mode, et ne prend pas ssl_mode :disabled).
      def tls_options
        case @s[:tls]
        when "required" then { ssl_mode: :required }
        when "verify" then { ssl_mode: :verify_identity, sslca: @s[:ssl_ca].to_s.empty? ? Forms::SYSTEM_CA : @s[:ssl_ca] }
        else {}
        end
      end

      def version_of(client) = client.query("SELECT VERSION() AS v").first["v"].to_s

      # MySQL 8.0 ou plus récent ; MariaDB refusé (schéma db/structure.sql : colonnes générées et index de MySQL 8).
      def version_ok?(version)
        return false if version.match?(/mariadb/i)

        major, minor = version.scan(/\d+/).first(2).map(&:to_i)
        major.to_i > 8 || (major.to_i == 8 && minor.to_i >= 0)
      end

      def grants(client) = client.query("SHOW GRANTS").flat_map(&:values).map(&:to_s)

      # MySQL 8.4 (défaut, mesuré le 11/12) : journal binaire actif ; CREATE TRIGGER exige alors SUPER (global : il n'existe
      # pas sur une base) ou log_bin_trust_function_creators=1, sinon ERROR 1419 à l'étape « Bases de données ».
      # SHOW GRANTS d'un ALL ON *.* donne la liste explicite des droits, SUPER compris.
      def binlog_blocks_triggers?(client)
        row = client.query("SELECT @@global.log_bin AS log_bin, @@global.log_bin_trust_function_creators AS trust").first
        return false unless row["log_bin"].to_i == 1 && row["trust"].to_i.zero?

        grants(client).none? { |grant| grant.match?(/\AGRANT\s.*\b(SUPER|ALL PRIVILEGES)\b.*\sON \*\.\* TO /) }
      end

      def table_count(client)
        names = self.class.databases(@s[:name]).map { |db| "'#{client.escape(db)}'" }.join(", ")
        client.query("SELECT COUNT(*) AS n FROM information_schema.tables WHERE table_schema IN (#{names})").first["n"].to_i
      end

      def result(status, account: nil, detail: nil, code: nil, retryable: false, cause: nil)
        Result.new(status: status, account: account, detail: detail, code: code, retryable: retryable, cause: cause)
      end
    end
  end
end
