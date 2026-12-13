# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-08, SECU-03 — G5 finale d'Axionyx (28/11 22h49), lecture du dossier : le compteur d'échecs de
# connexion était LU avant la requête (Rack::Attack) et INCRÉMENTÉ après (contrôleur) ; des mots de passe faux envoyés EN
# PARALLÈLE passaient tous le contrôle et étaient tous jugés, au-delà de 5 par compte et de 30 par adresse. Désormais
# chaque essai RÉSERVE sa place par un incrément atomique AVANT d'être jugé (refus si la valeur rendue dépasse la
# limite) ; un mot de passe juste rend sa place (rien ne recompte les succès). Hors transaction de test, un fil = une
# connexion (fils Puma) ; étape « hors transaction » de bin/ci (:perf).
RSpec.describe Seuil::LoginFailures, ".reserve! (concurrence)", :perf do
  self.use_transactional_tests = false

  before { Rack::Attack.cache.store.clear }
  after { Rack::Attack.cache.store.clear }

  # Mot de passe jugé « lentement » : sans réservation, tous les fils passent le contrôle avant le 1er échec compté.
  def slow_judgement!
    allow_any_instance_of(Authentication::Login).to receive(:call).and_wrap_original do |original, *args, **kwargs| # rubocop:disable RSpec/AnyInstance
      sleep 0.2
      original.call(*args, **kwargs)
    end
  end

  def race(logins, ip: "198.51.100.7")
    gate = Queue.new
    statuses = Queue.new
    threads = logins.map do |login|
      Thread.new do
        gate.pop
        response = Rack::MockRequest.new(Rails.application).post("/app/session", "REMOTE_ADDR" => ip,
                                                                                 params: { session: { login: login, password: "faux" } })
        statuses << response.status
      end
    end
    sleep 0.05
    logins.size.times { gate << true }
    threads.each(&:join)
    Array.new(statuses.size) { statuses.pop }
  end

  it "8 mots de passe faux simultanés sur UN compte : 5 jugés au plus, les autres refusés (429)" do
    slow_judgement!
    statuses = race(Array.new(8) { "inconnu.parallele" })
    expect(statuses.count(422)).to be <= 5
    expect(statuses.count(429)).to be >= 3
  end

  it "depuis UNE adresse (comptes différents), jamais plus d'essais jugés que la limite de l'adresse" do
    slow_judgement!
    allow(described_class).to receive(:limit).and_call_original
    allow(described_class).to receive(:limit).with("app/login/ip").and_return(3) # limite réduite : 8 fils tiennent dans le pool
    statuses = race(Array.new(8) { |i| "inconnu.#{i}" })
    expect(statuses.count(422)).to be <= 3
    expect(statuses.count(429)).to be >= 5
  end

  # Geste réel de la G5 finale (pile de développement, Solid Cache) : 8 essais simultanés → 6 jugés. La 1re écriture d'une
  # clé de Solid Cache (SELECT … FOR UPDATE sur une ligne absente, puis INSERT) se bloque mutuellement (deadlock MySQL) ;
  # le magasin basculait alors sur son compteur en mémoire, et des essais échappaient au compteur partagé. Le magasin
  # rejoue désormais l'incrément après un deadlock : la valeur rendue reste exacte.
  it "avec Solid Cache (magasin réel) : 8 réservations simultanées d'une clé neuve, exactement 5 acceptées, aucun repli" do
    store = Seuil::RateLimitStore.build(SolidCache::Store.new(namespace: "spec-reserve-#{SecureRandom.hex(4)}"))
    previous = Rack::Attack.cache.store
    Rack::Attack.cache.store = store
    logs = Queue.new
    allow(Rails.logger).to receive(:warn).and_wrap_original { |original, message| logs << message.to_s; original.call(message) }
    gate = Queue.new
    refused = Queue.new
    threads = Array.new(8) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          refused << described_class.reserve!("app/login/login", "neuf.parallele")
        end
      end
    end
    sleep 0.05
    8.times { gate << true }
    threads.each(&:join)
    outcomes = Array.new(refused.size) { refused.pop }
    expect([ outcomes.count(false), outcomes.count(true) ]).to eq([ 5, 3 ])
    expect(Array.new(logs.size) { logs.pop }.join).not_to include("rate_limit.store_failed")
  ensure
    Rack::Attack.cache.store = previous
  end
end
