# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-03, SECU-08 — (L3 de la relecture de sécurité du 27/11 15h05), ordre
# d'Axionyx du 28/11, lot C : « locked? » était lu HORS du verrou de ligne avant de juger le code ; des saisies parallèles
# (plusieurs adresses, chacune sous la limite par IP) passaient toutes le contrôle avant que le 10e échec soit écrit, et
# jugeaient bien plus de 10 codes avant la suspension. Le contrôle de suspension, le jugement du code et le décompte
# de l'échec se font maintenant sous le même verrou de ligne : à deux échecs de la suspension, des essais simultanés
# (3 fils) ne font juger que 2 codes de plus, jamais davantage.
# Hors transaction de test, un fil = une connexion (comme les fils Puma). Étape « hors transaction » de bin/ci (:perf).
RSpec.describe Authentication::Login, "#verify_otp (concurrence)", :perf do
  self.use_transactional_tests = false

  let(:user) do
    create(:user, :local, login: "secours-#{SecureRandom.hex(3)}", name: "Compte de secours").tap do |u|
      Authentication::Totp.enroll!(u, ROTP::Base32.random)
    end
  end

  after { User.where(id: user.id).delete_all }

  def race(threads)
    judged = Concurrent::AtomicFixnum.new
    allow(Authentication::Totp).to receive(:verify).and_wrap_original do |original, *args|
      judged.increment
      sleep 0.05 # jugement « lent » : sans verrou, tous les fils passent le contrôle avant le 1er échec écrit
      original.call(*args)
    end
    gate = Queue.new
    workers = Array.new(threads) do |i|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          described_class.new(ip: "198.51.100.#{i + 1}").verify_otp(User.find(user.id), "000000")
        end
      end
    end
    sleep 0.05
    threads.times { gate << true }
    workers.each(&:join)
    judged.value
  end

  it "à deux échecs de la suspension, des essais simultanés ne font juger que 2 codes ; suspendu au 10e échec, pas au-delà" do
    user.update_columns(failed_logins: User::LOCK_AFTER - 2) # rubocop:disable Rails/SkipsModelValidations
    threads = 3 # le journal d'audit prend une 2e connexion (ancre) : 3 fils tiennent dans le pool de test
    judged = race(threads)
    expect(judged).to eq(2)
    expect(user.reload).to have_attributes(failed_logins: User::LOCK_AFTER)
    expect(user).to be_locked
  end
end
