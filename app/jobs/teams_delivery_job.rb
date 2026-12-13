# frozen_string_literal: true

# Remise d'un message Teams (NOT-06, INT-10), sur le modèle de NotificationDeliveryJob : « queued » → « sending » sous
# verrou (jamais deux fois), texte rendu ici (TeamsText) et jamais stocké ni journalisé, indisponibilité passagère
# reprise, tout autre refus « failed ». Adaptateur de l'entité de la notification.
class TeamsDeliveryJob < ApplicationJob
  queue_as :default

  # Résilience (R3, panne Microsoft 365 des 12-13/11) : Teams indisponible → 3 essais rapprochés, puis l'avis part par
  # e-mail ; tout autre refus → e-mail aussi. Jamais perdu en silence, chaque repli est journalisé.
  retry_on Seuil::Adapters::Teams::Base::Unavailable, wait: 30.seconds, attempts: 3 do |job, error|
    notification = job.arguments.first
    notification.update!(status: "failed", error: error.class.name)
    Seuil::Audit.record("notification.failed", actor: "teams", subject: notification, after: { "reason" => "unavailable" })
    job.fall_back_to_email(notification, job.arguments.second)
  end

  def perform(notification, params)
    return unless claim(notification)
    # Destinataire recontrôlé à la remise (revue sécurité 1487bf9, LOW-2) : encore actif et membre de l'entité, sinon rien
    # ne part (ni Teams, ni repli e-mail : il n'a plus à connaître les visiteurs de l'entité). AVANT tout repli e-mail
    # (revue review_int10_audit, ligne 137 : Teams non relié repliait sur l'e-mail sans ce contrôle).
    return not_member!(notification) unless recipient_member?(notification)
    # Comme l'avis e-mail (NotificationDeliveryJob::STALE_AFTER, ligne 138) : un avis d'arrivée de plus de 2 h ne part
    # plus, ni dans Teams ni par repli e-mail (l'hôte apprendrait l'arrivée des heures après).
    return stale!(notification) if notification.created_at < NotificationDeliveryJob::STALE_AFTER.ago
    # Teams non relié, mal configuré ou simulé en production : jamais « envoyé », repli e-mail immédiat (revue 1487bf9).
    return unlinked!(notification, params) unless Seuil::Adapters.deliverable?(:teams, tenant: notification.tenant)

    begin
      text = TeamsText.render(notification.template, params, locale: notification.locale)
      ref = Seuil::Adapters.for(:teams, tenant: notification.tenant).post(recipient: notification.recipient, text: text)
    rescue Seuil::Adapters::Teams::Base::Unavailable
      notification.update!(status: "queued") # relance par retry_on
      raise
    rescue StandardError => e
      notification.update!(status: "failed", error: e.is_a?(Seuil::Adapters::Teams::Base::Error) ? e.message.first(64) : e.class.name)
      Seuil::Audit.record("notification.failed", actor: "teams", subject: notification, after: { "reason" => e.class.name.demodulize })
      fall_back_to_email(notification, params)
      return
    end
    notification.update!(status: "sent", sent_at: Time.current, provider_ref: ref.id.to_s.first(255))
    Seuil::Audit.record("notification.sent", actor: "teams", subject: notification, after: { "template" => notification.template })
  end

  # Repli e-mail de l'avis d'arrivée (R3) vers le destinataire Teams, s'il n'a pas déjà reçu l'e-mail de cette arrivée
  # (préférence « e-mail » gardée) ; journalisé.
  def fall_back_to_email(notification, params)
    check_in = params.to_h.symbolize_keys[:check_in]
    return if check_in.nil? || notification.recipient.blank?

    already = Notification.where(visit_id: notification.visit_id, channel: "email", template: "host_mailer.visitor_arrived")
                          .where(created_at: check_in.arrived_at..).any? { |n| n.recipient == notification.recipient }
    return if already

    Notifier.email(mailer: "HostMailer", action: "visitor_arrived", to: notification.recipient, locale: notification.locale,
                   visit: notification.visit, params: { check_in: check_in })
    Seuil::Audit.record("notification.queued", actor: "teams", subject: notification, after: { "template" => "host_mailer.visitor_arrived", "fallback" => "teams" })
  end

  private

  def recipient_member?(notification)
    User.where(email: notification.recipient.to_s.downcase).any? { |user| NotificationPreference.member?(user) }
  end

  def stale!(notification)
    notification.update!(status: "failed", error: "périmé")
    Seuil::Audit.record("notification.failed", actor: "teams", subject: notification, after: { "reason" => "stale" })
  end

  def not_member!(notification)
    notification.update!(status: "failed", error: "recipient_not_member")
    Seuil::Audit.record("notification.failed", actor: "teams", subject: notification, after: { "reason" => "not_member" })
  end

  def unlinked!(notification, params)
    notification.update!(status: "failed", error: "teams_unlinked")
    Seuil::Audit.record("notification.failed", actor: "teams", subject: notification, after: { "reason" => "unlinked" })
    fall_back_to_email(notification, params)
  end

  def claim(notification)
    notification.with_lock do
      next false unless notification.status == "queued"

      notification.update!(status: "sending", attempts: notification.attempts + 1)
    end
  end
end
