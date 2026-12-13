# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-01 (chiffrement au repos). Revue review_0965ca79 (HIGH, Axionyx du 16/11 08h22) : en
# production, un secret vide, resté à <A_REMPLIR>, égal à sa valeur de .env.example ou trop court refuse le démarrage.
RSpec.describe Seuil::ProductionSecrets do
  let(:good) { described_class::SECRETS.index_with { SecureRandom.hex(32) } }

  def guard(env, tasks: []) = described_class.guard!(env, production: true, tasks: tasks)

  it "accepte des secrets générés, et ne bloque ni la construction de l'image ni un autre environnement" do
    expect { guard(good) }.not_to raise_error
    expect { guard(good.except(*described_class::OPTIONAL)) }.not_to raise_error # facultatifs vides : permis
    expect { guard({ "SECRET_KEY_BASE_DUMMY" => "1" }, tasks: %w[assets:precompile]) }.not_to raise_error # image
    expect { guard({ "SECRET_KEY_BASE_DUMMY" => "1" }) }.to raise_error(described_class::Weak) # hors assets : jamais suspendue
    expect { described_class.guard!({}, production: false) }.not_to raise_error
  end

  it "refuse chaque cas en nommant la variable, jamais sa valeur" do
    cases = {
      good.merge("SEUIL_FILE_ENCRYPTION_KEY" => "") => "SEUIL_FILE_ENCRYPTION_KEY vide",
      good.merge("SECRET_KEY_BASE" => "<A_REMPLIR>") => "SECRET_KEY_BASE non rempli",
      good.merge("SEUIL_DATABASE_PASSWORD" => "generate-me") => "SEUIL_DATABASE_PASSWORD non rempli",
      good.merge("ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" => "court") => "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY trop court",
      good.merge("SEUIL_OPS_TOKEN" => "x" * 10) => "SEUIL_OPS_TOKEN trop court",
      good.merge("SEUIL_HOST" => "<A_REMPLIR>") => "SEUIL_HOST non rempli"
    }
    cases.each do |env, message|
      expect { guard(env) }.to raise_error(described_class::Weak, /#{Regexp.escape(message)}/)
    end
    expect { guard(good.merge("ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY" => "zq9-valeur")) }
      .to raise_error(described_class::Weak) { |error| expect(error.message).not_to include("zq9-valeur") } # jamais la valeur
  end

  # Arbitrage Axionyx du 09/12 19:25Z (V2-22) : le mot de passe du relais SMTP n'est pas choisi par le client.
  it "accepte un mot de passe SMTP court (relais externe), mais jamais une valeur d'exemple" do
    expect { guard(good.merge("SMTP_PASSWORD" => "relais-12")) }.not_to raise_error
    expect { guard(good.merge("SMTP_PASSWORD" => "<A_REMPLIR>")) }.to raise_error(described_class::Weak, /SMTP_PASSWORD non rempli/)
    expect { guard(good.merge("SEUIL_OPS_TOKEN" => "court")) }.to raise_error(described_class::Weak, /SEUIL_OPS_TOKEN trop court/)
  end

  # Axionyx 12h36 (revue de code 11h36) : verdicts structurés (issues) ; problems n'en est que le texte. Textes de démarrage
  # INCHANGÉS octet pour octet : comparés à l'implémentation d'avant filled? (99a3008d, present? d'ActiveSupport), recopiée ici comme
  # référence figée ; filled? = present? est prouvé à part (spec Unicode).
  def reference_problems(env, db_task:)
    required = db_task ? described_class::REQUIRED + described_class::REQUIRED_IN_DB_TASKS : described_class::REQUIRED
    dev = described_class.dev_values
    left = env.select { |_, value| described_class::PLACEHOLDERS.include?(value.to_s.strip) }.keys.sort.map { |name| "#{name} non rempli" }
    checked = described_class::SECRETS.filter_map do |name|
      value = env[name].to_s
      next if described_class::PLACEHOLDERS.include?(value.strip)
      next "#{name} vide" if value.empty? && required.include?(name)
      next if value.empty?
      next "#{name} égal à la valeur de .env.example" if dev[name].present? && value == dev[name]
      next "#{name} trop court (#{described_class::MIN_LENGTH} caractères au moins)" if value.length < described_class::MIN_LENGTH && !described_class::EXTERNAL.include?(name)
    end
    left + checked
  end

  it "problems = texte d'issues, octet pour octet comme avant (99a3008d), sur des environnements variés" do
    dev = described_class.dev_values
    envs = [ {}, good, good.merge("SEUIL_DATABASE_PASSWORD" => "a" * 27, "SMTP_PASSWORD" => "court"),
             good.merge("SECRET_KEY_BASE" => "", "SEUIL_DATABASE_ADMIN_PASSWORD" => "generate-me", "SMTP_HOST" => "<A_REMPLIR>"),
             good.merge("SEUIL_DATABASE_PASSWORD" => dev["SEUIL_DATABASE_PASSWORD"].to_s, "LDAP_BIND_PASSWORD" => "x"),
             good.merge("SEUIL_OPS_TOKEN" => " <A_REMPLIR> ", "SEUIL_FILE_ENCRYPTION_KEY" => "k" * 31) ]
    pairs = envs.product([ true, false ]).map { |env, db_task| [ described_class.problems(env, db_task: db_task), reference_problems(env, db_task: db_task) ] }
    expect(pairs).to all(satisfy { |now, before| now == before })
    expect(pairs.map(&:first).flatten.size).to be >= 15
    issues = described_class.issues(envs[3], db_task: true)
    expect(issues).to include([ "SECRET_KEY_BASE", :empty ], [ "SEUIL_DATABASE_ADMIN_PASSWORD", :placeholder ], [ "SMTP_HOST", :placeholder ])
    expect(described_class.problems(envs[3], db_task: true)).to eq(issues.map { |name, kind| "#{name} #{described_class::MESSAGES.fetch(kind)}" })
  end

  # Règle 5 : filled? remplace present? (problems tourne hors Rails dans l'assistant) : équivalence EXACTE.
  it "filled? vaut exactement present? d'ActiveSupport, espaces Unicode compris" do
    values = [ nil, "", " ", "\t\n", "\u00A0", "\u3000", "\u2003 ", "x", " x ", "\u00A0x" ]
    expect(values.map { |value| described_class.filled?(value) }).to eq(values.map(&:present?))
  end

  it "refuse une valeur de développement publiée dans .env.example" do
    published = "valeur-de-developpement-publiee-dans-le-depot-0123456789"
    allow(described_class).to receive(:dev_values).and_return("LDAP_BIND_PASSWORD" => published)
    expect { guard(good.merge("LDAP_BIND_PASSWORD" => published)) }
      .to raise_error(described_class::Weak, /LDAP_BIND_PASSWORD égal à la valeur de \.env\.example/)
  end

  it "contrôle chaque secret du modèle .env.production.example (un secret ajouté sans contrôle fait échouer)" do
    model = File.readlines(Rails.root.join(".env.production.example")).filter_map do |line|
      next if line.lstrip.start_with?("#") || !line.include?("=")

      line.chomp.split("=", 2)
    end.to_h
    secrets = model.keys.grep(/PASSWORD|SECRET|_KEY\b|_KEY_|TOKEN|SALT/).reject { |name| name.start_with?("SEUIL_SSO_") }
    expect(secrets - described_class::SECRETS - described_class::NOT_SECRETS.keys).to eq([])
    expect(described_class::REQUIRED + described_class::REQUIRED_IN_DB_TASKS - model.keys).to eq([])
  end

  # Revue de f81e9cb4 (MEDIUM, G5 Axionyx 08h27) : chaque secret est exigé là où le rôle Kamal l'utilise, d'après
  # config/deploy.yml (source unique, lue ici) : web et jobs démarrent sans le compte DDL, migrate l'exige.
  describe "selon le rôle de config/deploy.yml" do
    let(:deploy) { YAML.safe_load(ERB.new(File.read(Rails.root.join("config/deploy.yml"))).result, aliases: true) }

    # Environnement EXACT que Kamal donne au rôle : variables communes et du rôle, secrets remplis par l'exploitant.
    def role_env(role)
      clear = deploy.dig("env", "clear").to_h.merge(deploy.dig("servers", role, "env", "clear").to_h)
      secrets = deploy.dig("env", "secret").to_a + deploy.dig("servers", role, "env", "secret").to_a
      clear.transform_values(&:to_s).merge(secrets.index_with { |name| name.end_with?("_ADAPTER") ? "none" : SecureRandom.hex(32) })
    end

    def tasks_for(role) = role == "migrate" ? %w[db:migrate] : [] # alias migrate de Kamal : bin/rails db:migrate

    it "démarre web, jobs et migrate avec l'environnement que Kamal leur donne" do
      expect(deploy["servers"].keys).to match_array(%w[web jobs migrate])
      %w[web jobs migrate].each do |role|
        expect { guard(role_env(role), tasks: tasks_for(role)) }.not_to raise_error, role
      end
      expect(role_env("web")).not_to have_key("SEUIL_DATABASE_ADMIN_PASSWORD")
      expect { guard(role_env("web").except("SEUIL_DATABASE_ADMIN_PASSWORD")) }.not_to raise_error
    end

    it "refuse, rôle par rôle, un secret contrôlé du rôle vide (s'il est exigé), non rempli ou égal à sa valeur de développement" do
      %w[web jobs migrate].each do |role|
        env = role_env(role)
        controlled = env.keys & described_class::SECRETS
        expect(controlled).to include("SECRET_KEY_BASE", "SEUIL_FILE_ENCRYPTION_KEY"), role
        controlled.each do |name|
          expect { guard(env.merge(name => "<A_REMPLIR>"), tasks: tasks_for(role)) }.to raise_error(described_class::Weak, /#{name} non rempli/), "#{role} #{name}"
          published = "valeur-de-dev-publiee-#{name.downcase}-0123456789"
          allow(described_class).to receive(:dev_values).and_return(name => published)
          expect { guard(env.merge(name => published), tasks: tasks_for(role)) }.to raise_error(described_class::Weak, /#{name} égal/), "#{role} #{name}"
          allow(described_class).to receive(:dev_values).and_call_original
          required = described_class::REQUIRED + (role == "migrate" ? described_class::REQUIRED_IN_DB_TASKS : [])
          next unless required.include?(name)

          expect { guard(env.merge(name => ""), tasks: tasks_for(role)) }.to raise_error(described_class::Weak, /#{name} vide/), "#{role} #{name}"
        end
      end
      expect { guard(role_env("migrate").merge("SEUIL_DATABASE_ADMIN_PASSWORD" => ""), tasks: %w[db:migrate]) }
        .to raise_error(described_class::Weak, /SEUIL_DATABASE_ADMIN_PASSWORD vide/)
    end
  end
end
