# frozen_string_literal: true

# Remise d'un SMS par la passerelle de l'entité (NOT-07, INT-12), sur le modèle de NotificationDeliveryJob : la ligne
# `notifications` passe « queued » → « sending » sous verrou (un job rejoué n'envoie jamais deux fois) ; le texte est
# rendu ici, dans la langue de la notification, à partir de la liste blanche (SmsText) et n'est jamais stocké ni
# journalisé ; une indisponibilité passagère est reprise, tout autre refus marque la notification « failed ». Le suivi
# de remise est relu plus tard par SmsStatusJob.
class SmsDeliveryJob < ApplicationJob
  queue_as :default

  retry_on Seuil::Adapters::Sms::Base::Unavailable, wait: :polynomially_longer, attempts: 5 do |job, error|
    job.arguments.first.update!(status: "failed", error: error.class.name)
    job.release_credit(job.arguments.first)
    Seuil::Audit.record("notification.failed", actor: "sms", subject: job.arguments.first, after: { "reason" => "unavailable" })
  end

  # adapter_options : réglages de la remise pour ce SMS (délai court de l'alerte d'évacuation).
  def perform(notification, params, adapter_options = {})
    return unless claim(notification)

    begin
      body = SmsText.render(notification.template, params, locale: notification.locale)
      adapter = Seuil::Adapters.for(:sms, tenant: notification.tenant, **adapter_options.to_h.symbolize_keys)
      # SMS de démonstration remis par e-mail (Sms::DemoEmail) : il remet CETTE notification (texte, boîte, relais).
      adapter.notification = notification if adapter.respond_to?(:notification=)
      fallback = false
      unless Seuil::Adapters.usable?(adapter)
        # Passerelle non reliée ou simulée en production : jamais « envoyé » ; seule l'alerte
        # d'évacuation part alors par la passerelle de la PLATEFORME, si elle en a une réelle.
        return unlinked!(notification) unless notification.template == "sms.evacuation" && CrossTenant::Emergency.platform_sms_fallback?

        Rails.logger.warn({ event: "sms.tenant_unlinked_platform_fallback", template: notification.template }.to_json)
        adapter = Seuil::Adapters.for(:sms, **adapter_options.to_h.symbolize_keys)
        fallback = true
      end
      ref = begin
        adapter.send_sms(to: notification.recipient, body: body)
      rescue Seuil::Adapters::Sms::Base::Error => e
        raise unless platform_fallback?(notification, e)

        # Alerte d'évacuation refusée par le compte PROPRE de l'entité (jeton révoqué, 401/403) : repart par le compte de
        # la plateforme, qui marche (revue 9c594d1, LOW) ; journalisé, l'exploitant corrige le compte de l'entité.
        Rails.logger.warn({ event: "sms.tenant_account_refused", template: notification.template }.to_json)
        adapter = Seuil::Adapters::Sms::Gateway.new(**adapter_options.to_h.symbolize_keys)
        fallback = true
        adapter.send_sms(to: notification.recipient, body: body)
      end
    rescue Seuil::Adapters::Sms::Base::Unavailable
      notification.update!(status: "queued") # relance par retry_on
      raise
    rescue StandardError => e
      notification.update!(status: "failed", error: e.is_a?(Seuil::Adapters::Sms::Base::Error) ? e.message.first(64) : e.class.name)
      release_credit(notification) # rien n'est parti : le crédit réservé (NOT-07) est rendu
      Seuil::Audit.record("notification.failed", actor: "sms", subject: notification, after: { "reason" => e.class.name.demodulize })
      return
    end
    notification.update!(status: ref.status == "delivered" ? "delivered" : "sent", sent_at: Time.current, provider_ref: ref.id.to_s.first(255))
    Seuil::Audit.record("notification.sent", actor: "sms", subject: notification,
                                             after: { "template" => notification.template, "account" => fallback ? "platform_fallback" : nil }.compact)
    # Suivi de remise par le compte qui a envoyé : pas de suivi pour un repli (le compte de l'entité ne le connaît pas).
    SmsStatusJob.set(wait: SmsStatusJob::FIRST_CHECK).perform_later(notification) unless fallback || adapter.simulated? || ref.status == "delivered"
  end

  # Repli vers le compte de la plateforme : alerte d'évacuation seulement, compte propre de l'entité refusé à
  # l'authentification, plateforme reliée à une vraie passerelle.
  def platform_fallback?(notification, error)
    notification.template == "sms.evacuation" && !error.is_a?(Seuil::Adapters::Sms::Base::Unavailable) &&
      error.message.start_with?("passerelle SMS : authentification refusée") && notification.tenant.sms_gateway_override.present? &&
      Seuil::Adapters.name_for(:sms, tenant: notification.tenant) == "gateway"
  end

  def unlinked!(notification)
    notification.update!(status: "failed", error: "sms_unlinked")
    release_credit(notification)
    Seuil::Audit.record("notification.failed", actor: "sms", subject: notification, after: { "reason" => "unlinked" })
  end

  # Crédit réservé par Notifier.sms (SmsCredits), rendu quand la passerelle n'a rien accepté.
  def release_credit(notification)
    return if notification.template == "sms.evacuation" # hors plafonds (réserve de l'évacuation)

    SmsCredits.release!(tenant: notification.tenant, day: notification.created_at.to_date)
  end

  private

  def claim(notification)
    notification.with_lock do
      next false unless notification.status == "queued"

      notification.update!(status: "sending", attempts: notification.attempts + 1)
    end
  end
end
