# frozen_string_literal: true

# Révocation de l'identifiant Wi-Fi au départ (INT-04), sous la portée de l'entité ; reprise si le contrôleur ne
# répond pas.
class WifiRevokeJob < ApplicationJob
  queue_as :default

  retry_on Seuil::Adapters::Wifi::Base::Unavailable, wait: :polynomially_longer, attempts: 10 do |job, error|
    Seuil::Audit.record("wifi.failed", subject: job.arguments.first, after: { "reason" => error.class.name.demodulize, "operation" => "revoke" })
  end

  def perform(check_in)
    GuestWifi.revoke!(check_in)
  end
end
