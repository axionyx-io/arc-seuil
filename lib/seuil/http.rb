# frozen_string_literal: true

require "net/http"

module Seuil
  # Toute connexion HTTP sortante de l'application passe par ici (garde : spec/lib/seuil/http_spec.rb), selon QUI a
  # réglé l'adresse appelée :
  # - :tenant, adresse d'ENTITÉ (webhooks INT-08, fournisseur OIDC) : jamais le proxy d'environnement (HTTP(S)_PROXY).
  #   Un proxy reçoit le NOM et le résout lui-même, ce qui contourne l'adresse vérifiée par la garde SSRF (reprise DNS).
  #   L'appelant passe `address`, déjà vérifiée (WebhookEndpoint.safe_addresses, garde du SSO) ; la connexion se fait
  #   sur elle, SNI et certificat restent sur le nom ;
  # - :operator, adresse réglée par l'OPÉRATEUR dans l'environnement (Exos, UniFi, Microsoft 365, passerelle SMS,
  #   intranet, Teams par Power Automate) : le proxy d'entreprise reste permis (HTTP(S)_PROXY, NO_PROXY), comme Net::HTTP par défaut ;
  # - :internal, service de la MÊME pile compose (porte de web vers l'assistant, lib/seuil/installer/gate.rb) : jamais
  #   le proxy d'environnement ; seulement vers INTERNAL_TARGETS (liste fermée, hôte et port), et jamais depuis un
  #   processus Rails (la porte tourne sans Rails, avant que web ne lance l'application).
  module Http
    MODES = %i[tenant operator internal].freeze
    INTERNAL_TARGETS = [ [ "installer", 8080 ] ].freeze
    class Refused < ArgumentError; end

    module_function

    def new(uri, mode:, address: nil, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 10, write_timeout: nil)
      raise ArgumentError, "mode HTTP inconnu : #{mode.inspect}" unless MODES.include?(mode)
      raise ArgumentError, "adresse vérifiée réservée au mode :tenant" if address && mode != :tenant
      guard_internal!(uri) if mode == :internal

      http = mode == :operator ? Net::HTTP.new(uri.host, uri.port) : Net::HTTP.new(uri.host, uri.port, nil)
      http.ipaddr = address if address
      http.use_ssl = use_ssl
      http.open_timeout = open_timeout
      http.read_timeout = read_timeout
      http.write_timeout = write_timeout if write_timeout
      http
    end

    def start(uri, mode:, **options, &)
      new(uri, mode: mode, **options).start(&)
    end

    def guard_internal!(uri)
      raise Refused, "mode :internal refusé dans un processus Rails" if rails_process?
      raise Refused, "mode :internal : cible hors liste (#{uri.host}:#{uri.port})" unless
        uri.scheme == "http" && INTERNAL_TARGETS.include?([ uri.host, uri.port ])
    end

    def rails_process? = !!(defined?(::Rails) && ::Rails.respond_to?(:application) && ::Rails.application)
  end
end
