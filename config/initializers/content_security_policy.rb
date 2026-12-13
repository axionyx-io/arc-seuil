# frozen_string_literal: true

# Politique de sécurité du contenu (SECU-02, ADR-0009) : stricte par défaut, nonce par requête pour
# les scripts et styles, aucun cadre tiers. En développement SEULEMENT, le serveur Vite est autorisé, exactement tel
# qu'il est configuré (28/11 : 510 erreurs de console du robot, police et WebSocket refusés) :
# - origine des fichiers : config/vite.json (hôte et port vus par Rails, VITE_RUBY_HOST) ; vite.config.ts fixe la même
#   origine pour les polices et images (server.origin), jamais 0.0.0.0 ;
# - WebSocket du rechargement à chaud : hôte et port publiés (SEUIL_VITE_HMR_HOST, SEUIL_VITE_PORT, comme
#   vite.config.ts), plus la connexion directe de repli du client Vite sur l'origine des fichiers.
# Hors développement : aucune origine Vite (spec/config/content_security_policy_spec.rb).
module Seuil
  module ViteDevSources
    module_function

    # { assets: [ origine des fichiers ], sockets: [ WebSocket publié, WebSocket direct de repli ] }
    def call(env = ENV, config = ViteRuby.config)
      ws = config.https ? "wss" : "ws"
      hmr_host = env["SEUIL_VITE_HMR_HOST"].presence || "localhost"
      hmr_port = env["SEUIL_VITE_PORT"].presence || config.port
      { assets: [ "#{config.protocol}://#{config.host}:#{config.port}" ],
        sockets: [ "#{ws}://#{hmr_host}:#{hmr_port}", "#{ws}://#{config.host}:#{config.port}" ].uniq }
    end
  end
end

Rails.application.configure do
  vite_dev = Rails.env.development? ? Seuil::ViteDevSources.call : { assets: [], sockets: [] }
  vite_assets = vite_dev[:assets]

  config.content_security_policy do |policy|
    policy.default_src :self
    policy.base_uri    :self
    policy.font_src    :self, :data, *vite_assets
    policy.img_src     :self, :data, :blob, *vite_assets
    policy.media_src   :self, :blob
    policy.object_src  :none
    policy.script_src  :self, *vite_assets
    # Styles : fichiers de l'origine seulement ; les styles des composants Vue sont des fichiers CSS construits par Vite.
    # Le serveur Vite de développement injecte ses styles en ligne : 'unsafe-inline' seulement en développement
    # (B14 lot 3 ; spec/system/csp_violations_spec.rb impose la politique et relève toute violation).
    policy.style_src   :self, *vite_assets, *(Rails.env.development? ? [ :unsafe_inline ] : [])
    # Temps réel (REC-02, URG-03) : le seul WebSocket de l'origine (/cable), en plus de 'self' que tous les
    # navigateurs n'étendent pas à ws:/wss:.
    # La source est évaluée dans le contrôleur, ou dans la requête elle-même hors contrôleur (montage /cable).
    policy.connect_src :self, lambda {
      req = respond_to?(:request) ? request : self
      "#{req.ssl? ? 'wss' : 'ws'}://#{req.host_with_port}/cable"
    }, *vite_assets, *vite_dev[:sockets]
    policy.worker_src :self, :blob
    policy.manifest_src :self
    policy.form_action :self
    policy.frame_ancestors :none
    # Requêtes « http: » de la page réécrites en https SEULEMENT quand l'application est servie en HTTPS (assume_ssl,
    # SEUIL_ASSUME_SSL, réglé par l'assistant d'installation selon l'adresse choisie). Installation d'essai en http://
    # sur le réseau local (installation d'essai du 09/12) : la directive envoyait l'activation du kiosque en https sous WebKit,
    # vers un port qui ne parle pas TLS, et l'iPad d'essai ne s'activait pas. Développement et test : jamais.
    policy.upgrade_insecure_requests if config.assume_ssl && !(Rails.env.development? || Rails.env.test?)
    # Violations signalées par les navigateurs (G5 B14) : journal assaini, débit limité (Ops::CspReportsController).
    policy.report_uri "/csp-reports"
  end

  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]
end
