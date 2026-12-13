# frozen_string_literal: true

require "rails_helper"
require "rake"

# Exigences couvertes : SECU-08 (débit de connexion), outil de recette seuil:recette:unlock. Audit de recette du 16/11
# (LOW) : sans argument, la tâche annonçait « tous les compteurs effacés » mais le débit de demo.verrou restait (429
# aussitôt) : Seuil::RateLimitStore#clear faisait un TRUNCATE de Solid Cache, refusé au compte applicatif puis avalé par
# le coupe-circuit. Désormais : DELETE des seules entrées de Rack::Attack de l'espace de noms. Contre-épreuve : sur
# 89f788ce, la clé d'une autre application du cache disparaît et le message ne compte rien.
RSpec.describe "Tâche seuil:recette:unlock (débit de connexion de la recette)", type: :request do
  let(:namespace) { "spec-unlock-#{SecureRandom.hex(4)}" }
  let(:store) { Seuil::RateLimitStore.build(SolidCache::Store.new(namespace: namespace)) }

  before { Rails.application.load_tasks unless Rake::Task.task_defined?("seuil:recette:unlock") }

  around do |example|
    previous = Rack::Attack.cache.store
    Rack::Attack.cache.store = store
    example.run
  ensure
    Rack::Attack.cache.store = previous
  end

  def unlock(*args)
    Rake::Task["seuil:recette:unlock"].reenable
    expect { Rake::Task["seuil:recette:unlock"].invoke(*args) }.to output(/compteurs/).to_stdout
  end

  def count(key) = Rack::Attack.cache.count(key, 15.minutes)

  it "sans argument, remet à zéro tous les compteurs de Rack::Attack de la base du cache, et rien d'autre" do
    6.times { count("app/login/login:demo.verrou") }
    3.times { count("app/login/ip:10.0.0.9") }
    store.primary.write("tableau-de-bord", "garde-moi")
    other = SolidCache::Store.new(namespace: "#{namespace}-autre")
    other.write("rack::attack:1:app/login/login:x", 5)
    unlock
    expect([ count("app/login/login:demo.verrou"), count("app/login/ip:10.0.0.9") ]).to eq([ 1, 1 ])
    expect(store.primary.read("tableau-de-bord")).to eq("garde-moi")
    expect(other.read("rack::attack:1:app/login/login:x")).to eq(5)
  end

  it "annonce le nombre d'entrées effacées en base" do
    4.times { count("app/login/login:demo.verrou") }
    Rake::Task["seuil:recette:unlock"].reenable
    expect { Rake::Task["seuil:recette:unlock"].invoke }.to output(/1 entrées en base/).to_stdout
  end

  # Échecs comptés par le contrôleur (Seuil::LoginFailures, défaut cadré par Axionyx le 28/11 19h39).
  it "avec un identifiant, ne remet à zéro que les échecs de ce compte" do
    4.times { Seuil::LoginFailures.failed!("app/login/login", "demo.verrou") }
    4.times { Seuil::LoginFailures.failed!("app/login/login", "autre") }
    unlock("demo.verrou")
    expect(%w[demo.verrou autre].map { |login| Seuil::LoginFailures.count("app/login/login", login) }).to eq([ 0, 4 ])
  end

  it "avec une adresse, remet aussi à zéro les échecs de mot de passe et de code de cette adresse" do
    3.times { Seuil::LoginFailures.failed!("app/login/ip", "10.0.0.9") }
    3.times { Seuil::LoginFailures.failed!("app/otp/ip", "10.0.0.9") }
    unlock("", "10.0.0.9")
    expect(%w[app/login/ip app/otp/ip].map { |rule| Seuil::LoginFailures.count(rule, "10.0.0.9") }).to eq([ 0, 0 ])
  end

  # Production : le compte applicatif n'a pas TRUNCATE (ADR-0006) ; la base de test l'accorde, d'où le refus simulé.
  it "remet le débit à zéro même quand la base refuse de vider tout le cache (compte applicatif de production)" do
    6.times { count("app/login/login:demo.verrou") }
    allow(store.primary).to receive(:clear).and_raise(ActiveRecord::StatementInvalid, "TRUNCATE command denied")
    unlock
    expect(count("app/login/login:demo.verrou")).to eq(1)
  end

  # G5 finale d'Axionyx (28/11 22h49) : outil de recette refusé hors test et hors démonstration ; chaque levée de
  # suspension ou de verrou est journalisée comme seuil:unlock (acteur « console », aucune donnée personnelle).
  describe "garde et journal (G5 finale)" do
    let(:production) { ActiveSupport::EnvironmentInquirer.new("production") }

    it "refuse hors test et hors démonstration, avec un message clair, sans rien lever" do
      user = create(:user, login: "suspendu.prod", failed_logins: 10, locked_at: Time.current)
      allow(Rails).to receive(:env).and_return(production)
      allow(Seuil::Demo).to receive(:enabled?).and_return(false)
      Rake::Task["seuil:recette:unlock"].reenable
      expect { Rake::Task["seuil:recette:unlock"].invoke }
        .to raise_error(SystemExit).and output(/refusé : outil de recette.*SEUIL_DEMO_MODE=1/m).to_stderr
      expect(user.reload.failed_logins).to eq(10)
    end

    it "en démonstration, lève et journalise chaque compte (acteur console, détail sans donnée personnelle)" do
      ldap = create(:user, login: "suspendu.demo", failed_logins: 10, locked_at: Time.current)
      local = create(:user, :local, login: "secours.demo", failed_logins: 10, locked_at: Time.current)
      allow(Rails).to receive(:env).and_return(production)
      allow(Seuil::Demo).to receive(:enabled?).and_return(true)
      unlock
      expect([ ldap.reload.locked?, local.reload.locked? ]).to eq([ false, false ])
      events = CrossTenant::AuditTrail.global_events.select { |e| %w[two_factor.unlocked rescue_account.unlocked].include?(e.action) }
      expect(events.map { |e| [ e.action, e.subject_id, e.actor_label, e.after_data ] })
        .to contain_exactly([ "two_factor.unlocked", ldap.id, "console", { "by" => "console" } ],
                            [ "rescue_account.unlocked", local.id, "console", { "by" => "console" } ])
    end
  end

  # Écart fermé avant fusion : l'effacement des COMPTEURS de limite ne laissait aucune trace.
  # rate_limit.reset, acteur « console », au journal commun et à celui des entités du compte connu ; même règle que les
  # lignes de connexion (identifiant et adresse en clair, jamais de secret). Rien à effacer : AUCUNE ligne (choix).
  describe "journal de l'effacement des compteurs (rate_limit.reset)" do
    let(:acme) { create(:tenant, :acme) }

    def resets = CrossTenant::AuditTrail.global_events.select { |e| e.action == "rate_limit.reset" }

    it "compte connu : une ligne au journal commun ET à celui de son entité, sujet le compte, sans secret" do
      Seuil::Permissions.install_built_in_roles!
      user = create(:user, login: "demo.verrou")
      with_tenant(acme) { create(:role_assignment, user: user, role: Role.built_in.find_by!(key: "reception")) }
      3.times { Seuil::LoginFailures.failed!("app/login/login", "demo.verrou") }
      unlock("demo.verrou")
      event = resets.sole
      expect([ event.actor_label, event.subject_id, event.after_data ]).to eq([ "console", user.id, { "counters" => "account", "cleared" => 1 } ])
      expect(CrossTenant::AuditTrail.journal(acme).where(action: "rate_limit.reset").count).to eq(1)
    end

    it "adresse et identifiant inconnu : la ligne dit l'adresse et l'identifiant saisi (comme une ligne de connexion)" do
      Seuil::LoginFailures.failed!("app/login/ip", "10.0.0.9")
      Seuil::LoginFailures.failed!("app/login/login", "inconnu.x")
      unlock("inconnu.x", "10.0.0.9")
      expect(resets.sole.after_data).to eq("counters" => "account_and_address", "cleared" => 2, "login" => "inconnu.x", "address" => "10.0.0.9")
    end

    it "sans argument : une ligne « tous » ; rien à effacer (avec ou sans argument) : aucune ligne" do
      unlock("personne")
      unlock
      expect(resets).to be_empty
      Seuil::LoginFailures.failed!("app/login/ip", "10.0.0.9")
      unlock
      expect(resets.sole.after_data).to include("counters" => "all", "cleared" => 1)
    end
  end
end
