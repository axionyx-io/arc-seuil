# frozen_string_literal: true

module Seuil
  module Adapters
    module Wifi
      # Identifiant invité rendu par l'adaptateur (mot de passe en clair, chiffré en base par WifiCredential). `auth` :
      # « wpa » (mot de passe du réseau) ou « voucher » (code d'un bon d'accès sur un réseau ouvert à portail).
      Credential = Data.define(:external_id, :ssid, :username, :password, :valid_from, :valid_until, :auth) do
        def initialize(auth: "wpa", **) = super
      end
    end
  end
end
