# frozen_string_literal: true

module Seuil
  module Installer
    # En-têtes communs à l'assistant (app.rb) et à la porte (gate.rb) ; Ruby pur, sans Rails.
    module Headers
      # G5 FINAL : aucune fonction du navigateur n'est utile à l'assistant ni à la porte (ni caméra,
      # ni micro, ni position, ni plein écran…) : toutes refusées, pour la page et pour tout cadre. Pas de HSTS : l'assistant
      # tourne souvent en HTTP sur la boucle locale ou derrière le mandataire de l'exploitant, qui seul décide de HSTS pour
      # le nom (justification au guide, Axionyx).
      PERMISSIONS_POLICY = %w[
        accelerometer bluetooth camera display-capture fullscreen geolocation gyroscope hid magnetometer microphone midi
        payment publickey-credentials-get screen-wake-lock serial usb xr-spatial-tracking
      ].map { |feature| "#{feature}=()" }.join(", ").freeze
    end
  end
end
