# frozen_string_literal: true

module Seuil
  module Adapters
    module AccessControl
      # Contrôle d'accès simulé, en mémoire du processus (développement, démonstration, tests) : une émission et
      # son retrait se font dans des jobs distincts, l'état est donc partagé entre instances. Peut simuler des
      # pannes (fail_next!) pour tester la file de reprise (INT-02). Ce n'est jamais un système réel : les badges
      # qu'il émet portent adapter = « fake » et sont affichés comme simulés.
      class Fake < Base
        STORE = { people: {}, badges: {}, calls: [], failures: 0 }
        LOCK = Mutex.new

        def self.reset!
          LOCK.synchronize do
            STORE[:people].clear
            STORE[:badges].clear
            STORE[:calls].clear
            STORE[:failures] = 0
          end
        end

        # Les `times` prochains appels lèvent Unavailable (panne simulée).
        def self.fail_next!(times = 1)
          LOCK.synchronize { STORE[:failures] = times }
        end

        def initialize(**)
          super()
        end

        def fail_next!(times = 1) = self.class.fail_next!(times)

        def calls = STORE[:calls]

        def badges = STORE[:badges]

        def create_person(first_name:, last_name:, company: nil)
          guard!(:create_person)
          ref = "P-#{SecureRandom.hex(4)}"
          LOCK.synchronize do
            STORE[:people][ref] = Person.new(external_ref: ref, first_name: first_name, last_name: last_name, company: company)
          end
        end

        def issue_badge(person_ref, access_profile:, valid_until:)
          guard!(:issue_badge)
          raise Error, "personne inconnue" unless STORE[:people].key?(person_ref)

          ref = "B-#{SecureRandom.hex(4)}"
          LOCK.synchronize do
            STORE[:calls] << [ :issue_badge, ref, valid_until ]
            STORE[:badges][ref] = BadgeRef.new(external_ref: ref, access_profile: access_profile, issued_at: Time.current, status: "active")
          end
        end

        def revoke_badge(badge_ref)
          guard!(:revoke_badge)
          LOCK.synchronize do
            current = STORE[:badges].fetch(badge_ref.external_ref) { raise Error, "badge inconnu" }
            STORE[:badges][badge_ref.external_ref] = current.with(status: "revoked")
          end
        end

        def status(badge_ref)
          STORE[:badges].fetch(badge_ref.external_ref) { raise Error, "badge inconnu" }
        end

        def healthy?
          STORE[:failures].zero?
        end

        private

        def guard!(call)
          failing = LOCK.synchronize do
            STORE[:calls] << [ call ]
            next false unless STORE[:failures].positive?

            STORE[:failures] -= 1
            true
          end
          raise Unavailable, "contrôle d'accès injoignable (simulé)" if failing
        end
      end
    end
  end
end
