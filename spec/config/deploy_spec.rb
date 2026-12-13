# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §3.2 l. 127 (mises à jour gérées) et §8.1 l. 870 (déploiement Kamal 2) : config/deploy.yml
# se lit sans aucun serveur ni secret en dur (règle 7), sert l'image « production » du Dockerfile (code et assets dans
# l'image, utilisateur non root), sonde /up, rôle des tâches séparé, et chaque secret qu'il demande est bien un nom que
# l'application lit. Le déploiement réel attend les serveurs d'Axionyx.
RSpec.describe "Déploiement Kamal (config/deploy.yml)" do
  def deploy_config(env = {})
    previous = env.to_h { |key, _| [ key, ENV.fetch(key, nil) ] }
    env.each { |key, value| ENV[key] = value }
    YAML.safe_load(ERB.new(Rails.root.join("config/deploy.yml").read).result)
  ensure
    previous&.each { |key, value| ENV[key] = value }
  end

  it "prend serveurs, domaine et registre de l'environnement, sans rien de propre à une installation dans le fichier" do
    config = deploy_config("SEUIL_DEPLOY_WEB_HOSTS" => "192.0.2.11, 192.0.2.12", "SEUIL_DEPLOY_DOMAIN" => "seuil.acme.example",
                           "SEUIL_DEPLOY_JOBS_HOSTS" => nil)
    expect(config.dig("servers", "web", "hosts")).to eq(%w[192.0.2.11 192.0.2.12])
    expect(config.dig("servers", "jobs")).to include("hosts" => %w[192.0.2.11 192.0.2.12], "cmd" => "bin/jobs", "proxy" => false)
    expect(config.dig("proxy", "host")).to eq("seuil.acme.example")
    expect(config.dig("proxy", "healthcheck", "path")).to eq("/up")
    expect(config.dig("builder", "target")).to eq("production")
    expect(config.dig("env", "clear")).not_to have_key("SOLID_QUEUE_IN_PUMA")
    expect(config.dig("env", "clear", "SEUIL_STORAGE_SERVICE")).to eq("cloud")
  end

  it "ne contient aucune adresse ni aucun domaine d'Axionyx (règle 7)" do
    raw = Rails.root.join("config/deploy.yml").read.lines.reject { |line| line.lstrip.start_with?("#") }.join
    expect(raw).not_to match(/\b\d{1,3}(\.\d{1,3}){3}\b/)
    expect(raw).not_to match(/axionyx\.(ch|io|com)/i)
  end

  it "ne demande que des secrets que l'application lit, tous présents dans .env.example ou propres à Kamal" do
    config = deploy_config
    secrets = config.dig("env", "secret") + config.dig("servers", "migrate", "env", "secret")
    known = Rails.root.join(".env.example").read.scan(/^([A-Z_]+)=/).flatten + %w[SMTP_HOST SMTP_USER SMTP_PASSWORD] +
            %w[SEUIL_S3_ACCESS_KEY_ID SEUIL_S3_SECRET_ACCESS_KEY] # stockage objet de PERF-06 (lot4/perf06-montee-en-charge)
    expect(secrets - known).to eq([])
    expect(Rails.root.join(".gitignore").read).to include("/.kamal/secrets")
  end

  it "ne donne le compte de migration (DDL, ADR-0006) qu'au rôle migrate, jamais au web ni aux tâches" do
    config = deploy_config("SEUIL_DEPLOY_WEB_HOSTS" => "192.0.2.11")
    admin = %w[SEUIL_DATABASE_ADMIN_USER SEUIL_DATABASE_ADMIN_PASSWORD]
    expect(config.dig("env", "secret") & admin).to eq([])
    %w[web jobs].each { |role| expect(Array(config.dig("servers", role, "env", "secret")) & admin).to eq([]) }
    expect(config.dig("servers", "migrate", "env", "secret")).to match_array(admin)
    expect(config.dig("servers", "migrate")).to include("proxy" => false, "hosts" => %w[192.0.2.11])
    expect(config.dig("servers", "migrate", "cmd")).to include("exit 64") # démarré seul : refuse et s'arrête
    expect(config.dig("servers", "migrate", "cmd")).not_to include("db:migrate")
    expect(config.dig("aliases", "migrate")).to include("--roles=migrate", "bin/rails db:migrate")
    expect(config.dig("aliases", "deploy-app")).to eq("deploy --roles=web,jobs")
  end

  it "garde secrets, sauvegardes, restes de restauration et clés hors du contexte de construction" do
    ignored = Rails.root.join(".dockerignore").read
    expect(ignored).to include(".kamal/secrets", "backups", "config/*.key", ".env", "storage.before-restore-*", ".storage.restore-*")
  end

  it "construit une image de production autonome : code dans l'image, utilisateur non root, aucun outil de test" do
    dockerfile = Rails.root.join("Dockerfile").read
    build = dockerfile[/^FROM base AS production-build\n(.*?)^FROM /m, 1]
    final = dockerfile[/^FROM \$\{RUBY_IMAGE\} AS production\n(.*)\z/m, 1]
    expect(build).to include("COPY --chown=app:app . .", "BUNDLE_WITHOUT=development:test", "SECRET_KEY_BASE_DUMMY=1")
    # Image finale : Ruby seul et bibliothèques d'exécution, ni compilateur, ni git, ni Node, ni navigateur.
    expect(final).to include("USER app", "EXPOSE 8080", "COPY --from=production-build")
    expect(final).not_to match(/build-essential|\bgit\b|npm|node|playwright|chromium|FROM browser/i)
  end
end
