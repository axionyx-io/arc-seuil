# frozen_string_literal: true

module Seuil
  module Adapters
    module Wifi
      # Contrôleur Wi-Fi SIMULÉ : génère des identifiants aléatoires (SSID configurable), valables jusqu'à l'heure de fin
      # de la visite, et accepte leur révocation au départ. Sans état partagé entre processus (les identifiants émis sont
      # gardés par WifiCredential) : il reconnaît les siens à leur préfixe « W- ». Sur l'instance de démonstration, il
      # rend INT-04 exerçable, toujours affiché « Simulation » (audit neutre du 26/11 : « aucun contrôleur simulé »).
      class Fake < Base
        attr_reader :credentials

        # SSID : celui de la fiche du site pour l'entité (réglage « Nom du réseau » du Wi-Fi invités), sinon celui passé, sinon
        # « Guest-WiFi » : la simulation remet au visiteur le nom réglé par l'administrateur.
        def initialize(ssid: nil, site_tenant: nil, **)
          super()
          @ssid = site_tenant&.wifi_ssid.presence || ssid || "Guest-WiFi"
          @credentials = {}
          @revoked = Set.new
        end

        def create_guest(label:, valid_from:, valid_until:)
          raise Error, "période invalide" if valid_until <= valid_from

          id = "W-#{SecureRandom.hex(4)}"
          @credentials[id] = Credential.new(external_id: id, ssid: @ssid, username: "guest-#{label.to_s.parameterize.first(12)}-#{SecureRandom.hex(2)}",
                                            password: SecureRandom.alphanumeric(12), valid_from: valid_from, valid_until: valid_until)
        end

        # Un identifiant émis par ce simulateur (même par un autre processus) est révoqué une fois ; jamais un inconnu.
        def revoke_guest(external_id)
          return false if @revoked.include?(external_id)

          known = @credentials.delete(external_id).present? || external_id.to_s.match?(/\AW-\h{8}\z/)
          @revoked << external_id if known
          known
        end

        def healthy?
          true
        end
      end
    end
  end
end
