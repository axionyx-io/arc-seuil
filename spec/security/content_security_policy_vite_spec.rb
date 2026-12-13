# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : SECU-02 (CSP stricte), (ordre d'Axionyx du 28/11, lot C : 510 erreurs de
# console du robot sur la pile locale, la CSP de développement refusait le serveur Vite : police servie par
# http://0.0.0.0:3401, WebSocket du rechargement à chaud sur le port publié). La CSP de DÉVELOPPEMENT autorise
# exactement l'origine et les WebSocket du serveur Vite configurés (config/vite.json, SEUIL_VITE_HMR_HOST,
# SEUIL_VITE_PORT) ; celle de PRODUCTION n'en garde aucune trace, ni script ni style en ligne. Chaque politique est lue
# dans un processus Rails démarré dans son environnement, avec le port publié d'un worktree (7701).
RSpec.describe "CSP et serveur Vite de développement (SECU-02)", type: :task do
  let(:probe) do
    <<~RUBY
      csp = Rails.application.config.content_security_policy.directives
      puts JSON.generate(csp.transform_values { |v| Array(v).map { |s| s.respond_to?(:call) ? "(lambda)" : s.to_s } })
    RUBY
  end
  let(:published) { { "SEUIL_VITE_PORT" => "7701", "SEUIL_VITE_HMR_HOST" => "localhost" } }

  def directives(rails_env, env = {})
    base = rails_env == "production" ? ProductionAdapters::ENV_NONE.merge("SEUIL_HOST" => "seuil.exemple.ch") : {}
    out, status = Open3.capture2e(base.merge("RAILS_ENV" => rails_env).merge(published).merge(env), "bin/rails", "runner", probe,
                                  chdir: Rails.root.to_s)
    raise "démarrage en #{rails_env} impossible : #{out.lines.last(5).join}" unless status.success?

    JSON.parse(out.lines.last)
  end

  it "autorise en développement exactement l'origine des fichiers et les WebSocket du serveur Vite configurés" do
    csp = directives("development")
    origin = "http://localhost:3401"
    %w[script-src style-src font-src img-src connect-src].each { |d| expect(csp[d]).to include(origin), d }
    expect(csp["connect-src"]).to include("ws://localhost:7701", "ws://localhost:3401")
    vite = csp.values.flatten.grep(/:3401|:7701|0\.0\.0\.0/).uniq
    expect(vite).to contain_exactly(origin, "ws://localhost:7701", "ws://localhost:3401")
    expect(csp["script-src"]).not_to include("'unsafe-inline'", "'unsafe-eval'")
  end

  it "suit l'hôte et le port publiés du rechargement à chaud (SEUIL_VITE_HMR_HOST, SEUIL_VITE_PORT)" do
    csp = directives("development", "SEUIL_VITE_PORT" => "5601", "SEUIL_VITE_HMR_HOST" => "seuil.local")
    expect(csp["connect-src"]).to include("ws://seuil.local:5601", "ws://localhost:3401")
    expect(csp["connect-src"]).not_to include("ws://localhost:7701")
  end

  it "ne garde en production aucune origine Vite, aucun WebSocket autre que /cable, aucun script ni style en ligne" do
    csp = directives("production")
    expect(csp.values.flatten.grep(/localhost|:3401|:7701|0\.0\.0\.0|\Aws:|\Awss:|\Ahttp:/)).to eq([])
    expect(csp["style-src"]).to eq([ "'self'" ])
    expect(csp["script-src"]).to eq([ "'self'" ])
    %w[font-src img-src].each { |d| expect(csp[d]).to all(match(/\A('self'|data:|blob:)\z/)), d }
    expect(csp["connect-src"]).to eq([ "'self'", "(lambda)" ])
  end

  it "donne aux polices et images du serveur Vite l'origine que Rails écrit dans les balises (jamais l'hôte d'écoute)" do
    vite_config = Rails.root.join("vite.config.ts").read
    expect(vite_config).to match(/origin: devOrigin/)
    # Hôte : toujours celui de config/vite.json ; port : VITE_RUBY_PORT quand la pile est publiée sur un autre port
    # (worktree), sinon config/vite.json, la même règle que vite_ruby côté Rails : l'origine reste celle des balises.
    expect(vite_config).to include('`http://${viteJson.development.host}:${process.env.VITE_RUBY_PORT ?? viteJson.development.port}`')
    expect(JSON.parse(Rails.root.join("config/vite.json").read).dig("development", "host")).to eq("localhost")
  end
end
