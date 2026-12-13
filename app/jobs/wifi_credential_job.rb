# frozen_string_literal: true

# Création de l'identifiant Wi-Fi invité après l'arrivée (INT-04), sous la portée de l'entité ; un contrôleur
# injoignable est repris, puis l'échec est journalisé (l'arrivée, elle, est déjà enregistrée).
class WifiCredentialJob < ApplicationJob
  queue_as :default

  retry_on Seuil::Adapters::Wifi::Base::Unavailable, wait: :polynomially_longer, attempts: 5 do |job, error|
    Seuil::Audit.record("wifi.failed", subject: job.arguments.first, after: { "reason" => error.class.name.demodulize })
  end

  def perform(check_in)
    GuestWifi.issue!(check_in)
  rescue Seuil::Adapters::Wifi::Base::Unavailable
    raise
  rescue Seuil::Adapters::Wifi::Base::Error => e
    # Phrase du jour non saisie, réglage manquant… : arrivée enregistrée, Wi-Fi non remis, motif journalisé.
    Seuil::Audit.record("wifi.failed", subject: check_in, after: { "reason" => e.class.name.demodulize })
  end
end
