# frozen_string_literal: true

# Suivi de remise d'un SMS (INT-12, NOT-07) : relit le statut auprès de la passerelle 2 minutes, 15 minutes puis
# 2 heures après l'envoi ; « delivered » ou « failed » sont définitifs (un échec de remise est journalisé), au-delà la
# notification reste « sent » (la passerelle ne sait pas). Rien ne part d'ici : seule la ligne `notifications` change.
class SmsStatusJob < ApplicationJob
  queue_as :default

  FIRST_CHECK = 2.minutes
  NEXT_CHECKS = [ 15.minutes, 2.hours ].freeze

  def perform(notification, check = 0)
    return unless notification.channel == "sms" && notification.status == "sent" && notification.provider_ref.present?

    ref = Seuil::Adapters::Sms::MessageRef.new(id: notification.provider_ref, to: notification.recipient, status: "sent")
    status = Seuil::Adapters.for(:sms, tenant: notification.tenant).status(ref).status
    case status
    when "delivered" then notification.update!(status: "delivered")
    when "failed"
      notification.update!(status: "failed", error: "undelivered")
      Seuil::Audit.record("notification.failed", actor: "sms", subject: notification, after: { "reason" => "undelivered" })
    else
      wait = NEXT_CHECKS[check]
      self.class.set(wait: wait).perform_later(notification, check + 1) if wait
    end
  rescue Seuil::Adapters::Sms::Base::Unavailable
    wait = NEXT_CHECKS[check]
    self.class.set(wait: wait).perform_later(notification, check + 1) if wait
  end
end
