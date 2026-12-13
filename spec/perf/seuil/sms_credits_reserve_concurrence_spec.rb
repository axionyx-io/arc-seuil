# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07, URG-07 (anti-pompage SMS ; G5 du 13/11, LOW-1 tranché). Réservation du crédit SMS en
# concurrence, hors transaction de test : chaque fil a sa propre connexion (comme les fils Puma et les workers de la
# file). Au bord du plafond, deux réservations simultanées n'en laissent passer qu'une ; sur 20 tours et 4 fils, le
# compteur ne dépasse jamais le plafond. Étape « hors transaction » de bin/ci (:perf).
RSpec.describe SmsCredits, ".reserve! (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:tenant) { create(:tenant, name: "Crédit SMS #{SecureRandom.hex(3)}", slug: "credit-sms-#{SecureRandom.hex(4)}") }
  let(:day) { Date.new(2031, 1, 1) + rand(1000) } # un jour propre à cet exemple

  after { SmsCredit.where(day: day).delete_all }

  def race(threads, tenant:, gate:)
    results = Queue.new
    workers = Array.new(threads) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop # tous les fils partent ensemble
          results << (described_class.reserve!(tenant: tenant, day: day) ? :ok : :refused)
        rescue SmsCredits::Refused => e
          results << e.scope
        end
      end
    end
    sleep 0.05
    threads.times { gate << true }
    workers.each(&:join)
    Array.new(results.size) { results.pop }
  end

  it "ne laisse passer qu'une réservation sur deux simultanées au bord du plafond de la plateforme" do
    allow(described_class).to receive(:platform_limit).and_return(1)
    outcomes = race(2, tenant: nil, gate: Queue.new)
    expect(outcomes).to contain_exactly(:ok, :platform)
    expect(described_class.used(:platform, 0, day)).to eq(1)
  end

  it "ne dépasse jamais le plafond de l'entité ni celui de la plateforme, et rend le crédit de l'entité refusé par la plateforme" do
    allow(described_class).to receive_messages(tenant_limit: 8, platform_limit: 5)
    outcomes = Array.new(5) { race(4, tenant: tenant, gate: Queue.new) }.flatten
    expect(outcomes.count(:ok)).to eq(5)
    # Un refus « tenant » est possible en pleine course (crédit pris par des fils que la plateforme refuse ensuite) ;
    # aucun crédit ne reste pris à tort une fois la course finie.
    expect(outcomes - [ :ok ]).to all(satisfy { |scope| %i[platform tenant].include?(scope) })
    expect(described_class.used(:platform, 0, day)).to eq(5)
    expect(described_class.used(:tenant, tenant.id, day)).to eq(5) # crédits pris puis rendus quand la plateforme refuse
  end
end
