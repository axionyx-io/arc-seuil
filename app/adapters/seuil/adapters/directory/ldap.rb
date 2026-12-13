# frozen_string_literal: true

require "net/ldap"

module Seuil
  module Adapters
    module Directory
      # Annuaire LDAP / Active Directory (net-ldap). Recherche avec le compte de service, puis bind
      # avec le DN de l'utilisateur pour vérifier son mot de passe (SECU-03). Deux saveurs :
      #   active_directory : sAMAccountName, objectGUID (binaire), memberOf, userAccountControl
      #   openldap         : uid, entryUUID, memberOf (overlay memberof)
      class Ldap < Base
        FLAVORS = {
          "active_directory" => { login: "sAMAccountName", guid: "objectGUID", classes: "(objectClass=user)",
                                  attrs: %w[sAMAccountName objectGUID displayName cn mail department telephoneNumber manager memberOf userAccountControl] },
          "openldap" => { login: "uid", guid: "entryUUID", classes: "(objectClass=inetOrgPerson)",
                          attrs: %w[uid entryUUID cn displayName mail departmentNumber ou telephoneNumber manager memberOf employeeType pwdAccountLockedTime] }
        }.freeze
        ACCOUNT_DISABLED = 0x0002
        # Erreurs d'un annuaire en panne ou injoignable : toujours rendues en Unreachable (jamais une 500), seule sorte
        # d'erreur qui compte pour le coupe-circuit.
        NETWORK_ERRORS = [ Net::LDAP::Error, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::ETIMEDOUT, Errno::EHOSTUNREACH,
                           Errno::ENETUNREACH, Errno::EPIPE, SocketError, IOError, OpenSSL::SSL::SSLError, Timeout::Error ].freeze

        def initialize(config: Seuil.config[:ldap])
          super()
          @config = config.to_h.symbolize_keys
          @flavor = FLAVORS.fetch(@config.fetch(:flavor, "openldap").to_s) { raise ArgumentError, "flavor LDAP inconnu" }
        end

        def authenticate(login, password)
          return nil if login.blank? || password.blank?

          entry = search_entry(login_filter(login))
          return nil if entry.nil?

          person = to_person(entry)
          raise AccountDisabled, person.login unless person.active

          bounded { connection(auth: { method: :simple, username: entry.dn, password: password }).bind } ? person : nil
        rescue *NETWORK_ERRORS => e
          raise Unreachable, e.class.name.demodulize
        end

        def find_user(login)
          entry = search_entry(login_filter(login))
          entry && to_person(entry)
        rescue *NETWORK_ERRORS => e
          raise Unreachable, e.class.name.demodulize
        end

        def search_users(query, limit: 10)
          needle = Net::LDAP::Filter.escape(query.to_s.strip)
          return [] if needle.length < 3

          filter = Net::LDAP::Filter.construct("(&#{@flavor[:classes]}(|(#{@flavor[:login]}=*#{needle}*)(cn=*#{needle}*)(displayName=*#{needle}*)))")
          results = bounded { service_connection.search(base: base_dn, filter: filter, attributes: @flavor[:attrs], size: limit * 2) }
          raise Unavailable, "recherche LDAP sans réponse" if results.nil?

          results.map { |e| to_person(e) }.select(&:active).first(limit)
        rescue *NETWORK_ERRORS => e
          raise Unreachable, e.class.name.demodulize
        end

        # Une réponse incomplète (limite de taille, de temps, référence non suivie) lève Unavailable : la
        # synchronisation ne doit jamais prendre un annuaire tronqué pour des départs (INT-01, garde-fou).
        def each_user(&block)
          filter = Net::LDAP::Filter.construct(user_filter)
          people = []
          service_connection.search(base: base_dn, filter: filter, attributes: @flavor[:attrs], return_result: false) do |entry|
            people << to_person(entry)
          end
          result = service_connection.get_operation_result
          raise Unavailable, "recherche LDAP incomplète (code #{result.code})" unless result.code.zero?

          people.each(&block)
        rescue *NETWORK_ERRORS => e
          raise Unreachable, e.class.name.demodulize
        end

        def healthy?
          service_connection.bind
        rescue *NETWORK_ERRORS
          false
        end

        def circuit_key
          "directory:ldap:#{@config[:host]}:#{@config[:port]}"
        end

        private

        def base_dn
          @config.fetch(:base_dn)
        end

        def user_filter
          @config[:user_filter].presence || @flavor[:classes]
        end

        def login_filter(login)
          Net::LDAP::Filter.construct("(&#{user_filter}(#{@flavor[:login]}=#{Net::LDAP::Filter.escape(login.to_s.strip)}))")
        end

        def search_entry(filter)
          results = bounded { service_connection.search(base: base_dn, filter: filter, attributes: @flavor[:attrs], size: 1) }
          # net-ldap rend nil (et non une exception) quand le serveur refuse ou coupe la recherche : sans ce contrôle,
          # un annuaire en panne passerait pour « personne introuvable ».
          if results.nil?
            code = service_connection.get_operation_result.code
            raise Unavailable, "recherche LDAP refusée (code #{code})" unless [ 0, 4, 32 ].include?(code) # 4 : limite de taille, 32 : base absente
          end
          results&.first
        end

        # Délai total d'une opération interactive (connexion, recherche d'hôte) : net-ldap ne borne que l'ouverture de la
        # connexion ; un annuaire qui accepte la connexion puis ne répond plus bloquerait la requête sans limite.
        # Timeout.timeout est ASSUMÉ (revue 2a6bf76, LOW) : net-ldap 0.21 n'offre aucun délai de lecture de socket ; une
        # interruption en plein « ensure » de net-ldap ne peut laisser qu'une connexion à moitié lue, jamais réutilisée
        # (oubliée ci-dessous, connexion neuve à l'appel suivant), et aucune donnée n'est écrite par ces lectures.
        def bounded(&)
          Timeout.timeout(@config.fetch(:timeout, 5).to_i * 2, Timeout::Error, &)
        rescue Timeout::Error
          @service_connection = nil # interrompue en pleine lecture : connexion neuve à l'appel suivant (revue LOW-1)
          raise
        end


        def service_connection
          @service_connection ||= connection(auth: { method: :simple, username: @config[:bind_dn].presence, password: @config[:bind_password].presence })
        end

        def connection(auth:)
          options = { host: @config[:host], port: @config[:port], auth: auth, connect_timeout: @config.fetch(:timeout, 5) }
          case @config[:tls].to_s
          when "simple_tls", "start_tls"
            options[:encryption] = { method: @config[:tls].to_sym, tls_options: tls_options }
          end
          Net::LDAP.new(**options)
        end

        def tls_options
          opts = { min_version: OpenSSL::SSL::TLS1_2_VERSION }
          opts[:ca_file] = @config[:ca_file] if @config[:ca_file].present?
          opts[:verify_mode] = @config[:tls_verify].to_s == "false" ? OpenSSL::SSL::VERIFY_NONE : OpenSSL::SSL::VERIFY_PEER
          opts
        end

        def to_person(entry)
          Person.new(
            guid: guid_of(entry), login: first(entry, @flavor[:login]),
            name: first(entry, "displayName") || first(entry, "cn") || first(entry, @flavor[:login]),
            email: first(entry, "mail"), department: first(entry, "department") || first(entry, "departmentNumber") || first(entry, "ou"),
            phone: first(entry, "telephoneNumber"), manager_login: manager_login(entry),
            groups: Array(entry[:memberOf]).map(&:to_s), active: active?(entry)
          )
        end

        def guid_of(entry)
          raw = first(entry, @flavor[:guid])
          return raw if raw.nil? || @flavor[:guid] != "objectGUID"

          # objectGUID est binaire, dans l'ordre mixte propre à Microsoft.
          b = raw.b.bytes
          return raw.unpack1("H*") unless b.size == 16

          format("%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%s", b[3], b[2], b[1], b[0], b[5], b[4], b[7], b[6], b[8], b[9],
                 b[10..15].map { |x| format("%02x", x) }.join)
        end

        def active?(entry)
          if @flavor[:guid] == "objectGUID"
            (first(entry, "userAccountControl").to_i & ACCOUNT_DISABLED).zero?
          else
            # OpenLDAP : compte désactivé = verrou ppolicy (pwdAccountLockedTime) ou employeeType « disabled ».
            first(entry, "pwdAccountLockedTime").blank? && first(entry, "employeeType").to_s.casecmp("disabled") != 0
          end
        end

        def manager_login(entry)
          dn = first(entry, "manager")
          return nil if dn.blank?

          dn.split(",").first.to_s.split("=").last
        end

        def first(entry, attribute)
          value = entry[attribute]&.first
          value.is_a?(String) ? value.dup.force_encoding("UTF-8") : value
        end
      end
    end
  end
end
