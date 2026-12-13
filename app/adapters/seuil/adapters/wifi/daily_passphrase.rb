# frozen_string_literal: true

module Seuil
  module Adapters
    module Wifi
      # Wi-Fi invité sans contrôleur (Q2, décision par défaut) : SSID du site et PHRASE DU JOUR, saisie chaque jour par
      # l'administrateur de l'entité (site_tenants.wifi_passphrase, chiffrée) après l'avoir posée sur le réseau invité.
      # Rotation réelle (G5 PC2) : une phrase ne vaut que pour la journée de sa saisie, heure du site ; une phrase d'un
      # autre jour n'est JAMAIS remise (StalePassphrase : l'arrivée est enregistrée, le Wi-Fi non, l'échec journalisé),
      # et l'échéance remise au visiteur ne dépasse jamais la fin de cette journée. Aucun compte individuel : révocation
      # impossible (revoke_guest rend false, limite écrite à l'écran).
      class DailyPassphrase < Base
        class StalePassphrase < Error; end

        def initialize(site_tenant: nil, **)
          super()
          @site_tenant = site_tenant
        end

        def revocable? = false
        def manual? = true

        def create_guest(label:, valid_from:, valid_until:)
          raise Error, "période invalide" if valid_until <= valid_from
          raise Error, "SSID ou phrase d'accès non configurés pour ce site" unless configured?
          raise StalePassphrase, "phrase du jour non saisie" unless current?

          end_of_day = @site_tenant.wifi_passphrase_updated_at.in_time_zone(zone).end_of_day
          Credential.new(external_id: "passphrase-#{@site_tenant.wifi_passphrase_updated_at.to_i}", ssid: @site_tenant.wifi_ssid,
                         username: "-", password: @site_tenant.wifi_passphrase, valid_from: valid_from,
                         valid_until: [ valid_until, end_of_day ].min)
        end

        def revoke_guest(_external_id)
          false
        end

        # La phrase a-t-elle été saisie aujourd'hui (heure du site) ?
        def current?(now = Time.current)
          configured? && @site_tenant.wifi_passphrase_updated_at.present? &&
            @site_tenant.wifi_passphrase_updated_at.in_time_zone(zone).to_date == now.in_time_zone(zone).to_date
        end

        def healthy?
          current?
        end

        private

        def configured?
          @site_tenant.present? && @site_tenant.wifi_ssid.present? && @site_tenant.wifi_passphrase.present?
        end

        def zone
          @site_tenant.site.zone
        end
      end
    end
  end
end
