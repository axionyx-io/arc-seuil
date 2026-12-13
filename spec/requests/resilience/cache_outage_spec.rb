# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, URG-01, SECU-08, DISP-02 (résilience : base du cache en panne)
# Les compteurs de limitation de débit (Rack::Attack) vivent dans Solid Cache en production. Une base du cache qui casse
# en pleine requête ne doit jamais faire tomber une arrivée, et la limitation de débit doit rester active (repli en mémoire
# du processus). CHANGEMENT DE COMPORTEMENT VOULU (question de G5 d'Axionyx, 28/11 23h06) : pour la connexion (mot de
# passe) et les codes de double authentification, plus de repli en mémoire mais un échec FERMÉ — une nouvelle connexion
# est refusée (429) pendant la panne, une session déjà ouverte continue (spec/requests/resilience/
# auth_rate_limit_fail_closed_spec.rb). Ici, Solid Cache réel sur la base `cache` de test, comme en production.
RSpec.describe "Résilience : base du cache en panne (compteurs de limitation de débit)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let!(:delivery) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" } } }
  let(:answers) { { first_name: "Marie", last_name: "Curie", company: "Radium SA" } }
  let(:store) { Seuil::RateLimitStore.build(SolidCache::Store.new(namespace: "spec-#{SecureRandom.hex(4)}")) }

  around do |example|
    original = Rack::Attack.cache.store
    Rack::Attack.cache.store = store
    example.run
  ensure
    Rack::Attack.cache.store = original
  end

  def arrive
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: answers }
  end

  def break_cache!(error)
    %i[lock_and_write read write delete_by_key].each { |method| allow(SolidCache::Entry).to receive(method).and_raise(error) }
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  it "en production, le magasin construit depuis Rails.cache laisse remonter les erreurs passagères de Solid Cache" do
    built = Seuil::RateLimitStore.build(SolidCache::Store.new(namespace: "spec"))
    allow(SolidCache::Entry).to receive(:read).and_raise(ActiveRecord::ConnectionNotEstablished, "refused")
    expect { built.primary.read("k") }.to raise_error(ActiveRecord::ConnectionNotEstablished)
    expect(built.read("k")).to be_nil # repli en mémoire, sans erreur
  end

  it "base du cache saine : les compteurs vont dans Solid Cache, pas dans le repli" do
    arrive
    expect(response).to have_http_status(:created)
    expect(SolidCache::Entry.count).to be_positive
    expect(store.fallback.instance_variable_get(:@data)).to be_empty
  end

  [ ActiveRecord::ConnectionFailed.new("Lost connection to MySQL server during query"),
    ActiveRecord::StatementInvalid.new("The table 'solid_cache_entries' is full"),
    ActiveRecord::ReadOnlyError.new("Write query attempted while in readonly mode") ].each do |error|
    it "#{error.class.name.demodulize} : l'arrivée est enregistrée, une session ouverte continue, la liste d'urgence est servie" do
      sign_in("a.martin") # session ouverte avant la panne (une NOUVELLE connexion serait refusée : échec fermé)
      break_cache!(error)
      logs = []
      allow(Rails.logger).to receive(:warn).and_wrap_original { |original, message| logs << message.to_s; original.call(message) }
      arrive
      expect(response).to have_http_status(:created)
      get "/app/emergency", params: { site: site.public_id }, as: :json
      expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "Marie Curie" ])
      expect(logs.join).to include("rate_limit.store_failed")
      expect(logs.join).not_to include("a.martin", "Marie", "Curie")
    end
  end

  # Condition (2) de la G5 3b7fac9 : la seule limite par compte est la règle app/login/login de Rack::Attack (5 échecs en
  # 15 min, SECU-08). Pendant la panne du cache, elle était comptée en mémoire du processus ; depuis la question de G5
  # d'Axionyx du 28/11 23h06, l'échec est FERMÉ : aucun essai n'est jugé, aucun compteur en mémoire.
  [ ActiveRecord::ConnectionNotEstablished.new("Can't connect to MySQL server on 'mysql' (111)"),
    ActiveRecord::StatementInvalid.new("The table 'solid_cache_entries' is full") ].each do |error|
    it "#{error.class.name.demodulize} : toute connexion est refusée pendant la panne (échec fermé), rien en mémoire", :frozen_clock do
      break_cache!(error)
      statuses = Array.new(3) do
        post "/app/session", params: { session: { login: "a.martin", password: "mauvais-mot-de-passe" } }
        response.status
      end
      expect(statuses).to eq([ 429, 429, 429 ])
      post "/app/session", params: { session: { login: "a.martin", password: SignInHelpers::FAKE_PASSWORDS.fetch("acme") } }
      expect(response).to have_http_status(:too_many_requests)
      expect(store.auth_fallback.size).to eq(0)
    end
  end

  # MEDIUM de la revue Axionyx (3b7fac9) : le repli général évince ses plus anciennes clés, dont certaines viennent
  # du client. Les compteurs d'authentification ont leur repli à part : jamais évincés, plein → 429 pour eux seuls.
  def fail_login!(login, times)
    Array.new(times) do
      post "/app/session", params: { session: { login: login, password: "mauvais-mot-de-passe" } }
      response.status
    end
  end

  it "repli général inondé de clés : la connexion n'y est jamais comptée, elle reste refusée (échec fermé)", :frozen_clock do
    Rack::Attack.cache.store = Seuil::RateLimitStore.build(SolidCache::Store.new(namespace: "spec-flood"),
                                                           fallback: ActiveSupport::Cache::MemoryStore.new(size: 64.kilobytes))
    break_cache!(ActiveRecord::StatementInvalid.new("The table 'solid_cache_entries' is full"))
    general = Rack::Attack.cache.store.fallback
    2_000.times { |i| general.write("rack::attack:1:kiosk/search/device:#{i}", 1, expires_in: 60) } # évince l'ancien
    expect(fail_login!("a.martin", 2)).to eq([ 429, 429 ])
    expect(general.instance_variable_get(:@data).keys.grep(%r{app/login/})).to be_empty
  end

  it "panne : 429 pour une nouvelle connexion SEULEMENT (échec fermé), l'arrivée passe, journal sans clé", :frozen_clock do
    break_cache!(ActiveRecord::ConnectionNotEstablished.new("Can't connect to MySQL server on 'mysql' (111)"))
    logs = []
    allow(Rails.logger).to receive(:warn).and_wrap_original { |original, message| logs << message.to_s; original.call(message) }
    expect(fail_login!("a.martin", 1)).to eq([ 429 ])
    expect(logs.join).to include("rate_limit.store_failed")
    expect(logs.join).not_to include("a.martin", "127.0.0.1")
    arrive
    expect(response).to have_http_status(:created)
  end

  it "repli d'authentification : un login de 1 Mo n'occupe qu'une empreinte de 64 octets, jamais l'identifiant en clair" do
    counters = Seuil::RateLimitStore::AuthCounters.new
    huge = "rack::attack:1:app/login/login:#{'x' * 1.megabyte}"
    3.times { counters.increment(huge, 1, expires_in: 60) }
    keys = counters.instance_variable_get(:@data).keys
    expect([ keys.size, keys.first.bytesize, counters.read(huge) ]).to eq([ 1, 64, 3 ])
    expect(keys.first).not_to include("app/login", "xxx")
    expect(counters.delete(huge)).to be(true)
  end

  it "base du cache injoignable : le coupe-circuit s'ouvre, plus aucune attente, et la limitation reste active", :frozen_clock do
    break_cache!(ActiveRecord::ConnectionNotEstablished.new("Can't connect to MySQL server on 'mysql' (111)"))
    statuses = Array.new(11) do
      post "/kiosk/arrivals/lookup", params: { code: "inconnu" }
      response.status
    end
    expect(statuses.first(10)).not_to include(429, 500)
    expect(statuses.last).to eq(429) # 10 par minute et par appareil (kiosk/arrival/device), comptés en mémoire
    expect(Seuil::CircuitBreaker.open?(Seuil::RateLimitStore::CIRCUIT)).to be(true)
    expect(SolidCache::Entry).to have_received(:lock_and_write).at_most(3).times
  end

  # Revue 3b7fac9 (LOW) : table pleine, les échus ne sont purgés qu'une fois par seconde (pas à chaque nouvelle clé).
  it "repli d'authentification plein : purge les échus au plus une fois par seconde", :frozen_clock do
    counters = Seuil::RateLimitStore::AuthCounters.new(max_entries: 2)
    2.times { |i| counters.increment("k#{i}", 1, expires_in: 1) } # plein
    travel 2.seconds
    expect(counters.increment("k2", 1, expires_in: 60)).to eq(1) # purge : k0 et k1 échus
    counters.increment("k3", 1, expires_in: 0.1) # plein de nouveau
    travel 0.5.seconds, with_usec: true # k3 échu, mais la dernière purge date de 0,5 s
    expect(counters.increment("k4", 1, expires_in: 60)).to eq(Seuil::RateLimitStore::AuthCounters::FULL)
    travel 0.6.seconds, with_usec: true
    expect(counters.increment("k4", 1, expires_in: 60)).to eq(1)
  end
end
