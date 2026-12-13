# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : SECU-02 (HTTPS obligatoire, HSTS, CSP stricte, cookies Secure ; upgrade-insecure-requests en HTTPS
# seulement, installation d'essai en http://). La configuration de PRODUCTION
# est lue dans un processus Rails démarré en RAILS_ENV=production (sans connexion à la base) : ce que la suite de tests,
# en environnement test, ne voit pas. TLS 1.2 minimum : assuré par le proxy (docs/installation.md).
RSpec.describe "Configuration de production (SECU-02)", type: :task do
  let(:probe) do
    <<~RUBY
      c = Rails.application.config
      csp = c.content_security_policy.directives
      puts JSON.generate(
        force_ssl: c.force_ssl, assume_ssl: c.assume_ssl, hsts: c.ssl_options[:hsts],
        hosts: c.hosts.map(&:to_s), style_src: csp["style-src"], script_src: csp["script-src"],
        upgrade: csp.key?("upgrade-insecure-requests"), log_level: c.log_level.to_s,
        # En-tête réellement rendu pour une requête en clair (la source /cable dépend de la requête).
        header: c.content_security_policy.build(ActionDispatch::Request.new(Rack::MockRequest.env_for("http://seuil.exemple.ch/kiosk"))),
        filtered: Rails.application.config.filter_parameters.map(&:to_s),
        permissions: c.action_dispatch.default_headers["Permissions-Policy"],
        mailer_url: Rails.application.routes.url_helpers.guest_link_url("jeton", **ActionMailer::Base.default_url_options)
      )
    RUBY
  end

  def production(env = {})
    out, status = Open3.capture2e(ProductionAdapters::ENV_NONE.merge("RAILS_ENV" => "production", "SEUIL_HOST" => "seuil.exemple.ch").merge(env),
                                  "bin/rails", "runner", probe, chdir: Rails.root.to_s)
    raise "démarrage en production impossible : #{out.lines.last(5).join}" unless status.success?

    JSON.parse(out.lines.last)
  end

  it "force HTTPS avec HSTS d'un an, n'autorise que l'hôte configuré et garde une CSP sans style ni script en ligne" do
    config = production
    expect(config).to include("force_ssl" => true, "assume_ssl" => true, "upgrade" => true, "log_level" => "info")
    expect(Integer(config.dig("hsts", "expires"))).to eq(1.year.to_i)
    expect(config["hosts"]).to include("seuil.exemple.ch")
    expect(config["style_src"]).to eq([ "'self'" ])
    expect(config["script_src"]).not_to include("'unsafe-inline'", "'unsafe-eval'")
    expect(config["permissions"]).to include("camera=(self)")
    expect(config["filtered"].join(" ")).to include("passw", "token", "secret")
  end

  # Installation (09/12) : l'assistant accepte une adresse http:// pour un essai sur le réseau local (SEUIL_ASSUME_SSL
  # et SEUIL_FORCE_SSL à false). La CSP ne doit alors pas demander upgrade-insecure-requests : WebKit envoyait le POST
  # d'activation du kiosque en https vers un port en clair. Servie en HTTPS (défaut), la directive reste.
  it "pose upgrade-insecure-requests seulement si l'application est servie en HTTPS (SEUIL_ASSUME_SSL)" do
    https = production
    expect(https).to include("assume_ssl" => true, "upgrade" => true)
    expect(https["header"].split(";").map(&:strip)).to include("upgrade-insecure-requests")

    http = production("SEUIL_ASSUME_SSL" => "false", "SEUIL_FORCE_SSL" => "false")
    expect(http).to include("assume_ssl" => false, "force_ssl" => false, "upgrade" => false)
    expect(http["header"]).not_to include("upgrade-insecure-requests")
    expect(http["header"].split(";").map(&:strip)).to include("default-src 'self'", "connect-src 'self' ws://seuil.exemple.ch/cable")
    # Le reste de la politique est le même dans les deux cas.
    expect(http["header"].split(";").map(&:strip)).to eq(https["header"].split(";").map(&:strip) - [ "upgrade-insecure-requests" ])
  end

  it "construit les liens des e-mails sur l'hôte configuré, en HTTPS (invitations, liens visiteur)" do
    expect(production["mailer_url"]).to eq("https://seuil.exemple.ch/visit/jeton")
  end

  it "refuse de démarrer sans hôte configuré" do
    out, status = Open3.capture2e(ProductionAdapters::ENV_NONE.merge("RAILS_ENV" => "production", "SEUIL_HOST" => ""), "bin/rails", "runner", "puts 1",
                                  chdir: Rails.root.to_s)
    expect([ status.success?, out ]).to match([ false, /SEUIL_HOST/ ])
  end
end
