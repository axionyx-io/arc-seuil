# frozen_string_literal: true

# Remise d'une notification e-mail par l'adaptateur de messagerie (INT-03) ; statut et référence du fournisseur
# consignés dans `notifications`. Le job porte l'entité (ApplicationJob) : le message est rendu sous sa portée.
# Une notification passe « queued » → « sending » sous verrou : un job rejoué n'envoie jamais deux fois
# (relecture b15) ; toute erreur autre qu'une indisponibilité passagère la marque « failed », journalisée.
#
# Transport de secours (résilience, leçon de la panne Microsoft 365 des 12-13/11/2026, 18 h sans Outlook) : si le
# transport principal (Graph) est indisponible et qu'un transport de secours est configuré (SEUIL_MESSAGING_FALLBACK,
# en pratique le relais SMTP de l'installation), le message part aussitôt par celui-ci : l'hôte est prévenu de
# l'arrivée de son visiteur au lieu d'un échec définitif après cinq tentatives (≈ 6 min). Coupe-circuit sur le principal (3 indisponibilités en
# 30 s, puis 60 s sans l'appeler, une sonde ensuite) : pendant une panne, les envois ne l'attendent plus. Le journal note le transport utilisé, jamais l'adresse.
class NotificationDeliveryJob < ApplicationJob
  queue_as :default

  # Relances d'une messagerie indisponible étalées sur ≈ 23 h (résilience P5 : la panne Microsoft 365 du 12-13/11 a duré
  # plus de 18 h ; avant, 5 relances en ≈ 6 min perdaient aussi les invitations quand aucun secours n'est configuré).
  RETRY_WAITS = [ 30.seconds, 2.minutes, 5.minutes, 15.minutes, 30.minutes, 1.hour, 2.hours, 3.hours, 4.hours, 4.hours,
                  4.hours, 4.hours ].freeze
  # Messages qui n'ont plus de sens en retard : l'hôte apprendrait l'arrivée de son visiteur des heures après, le
  # visiteur recevrait un accès Wi-Fi déjà échu. Au-delà de STALE_AFTER, ils ne partent jamais (« périmé », journalisé).
  # Alerte de dépassement (REC-09) : même règle que l'avis d'arrivée (revue d23dabe, LOW).
  TIME_SENSITIVE = %w[host_mailer.visitor_arrived host_mailer.visitor_overstay visitor_mailer.wifi].freeze
  STALE_AFTER = 2.hours
  # Messages au visiteur sur une visite À VENIR (invitation, modification, annulation, rappel de la veille) : partis EN
  # RETARD (en attente depuis plus de STALE_AFTER) pour une visite déjà finie, ils ne partent plus (revue d23dabe, LOW :
  # après 23 h de relances, une invitation arrivait pour une visite passée). Un message créé à l'instant part toujours,
  # même si le créneau de la visite du jour est passé (le visiteur peut encore venir : régression de 2095cd3, emails_followed).
  VISIT_BOUND = Notifier::INVITATION_TEMPLATES

  retry_on Seuil::Adapters::Messaging::Base::Unavailable, wait: ->(executions) { RETRY_WAITS.fetch(executions - 1, RETRY_WAITS.last) },
                                                          attempts: RETRY_WAITS.size + 1 do |job, error|
    job.arguments.first.update!(status: "failed", error: error.class.name)
    Seuil::Audit.record("notification.failed", actor: "messaging", subject: job.arguments.first, after: { "reason" => "unavailable" })
  end

  # Identifiants refusés (Misconfigured) : relances espacées sur ≈ 22 h, jamais au rythme d'une panne (le relais
  # verrouillerait le compte) ; déclaré après Unavailable, donc prioritaire pour cette sous-classe.
  AUTH_RETRY_WAITS = [ 1.hour, 3.hours, 6.hours, 12.hours ].freeze
  retry_on Seuil::Adapters::Messaging::Base::Misconfigured, wait: ->(executions) { AUTH_RETRY_WAITS.fetch(executions - 1, AUTH_RETRY_WAITS.last) },
                                                            attempts: AUTH_RETRY_WAITS.size + 1 do |job, error|
    job.arguments.first.update!(status: "failed", error: error.class.name)
    Seuil::Audit.record("notification.failed", actor: "messaging", subject: job.arguments.first, after: { "reason" => "misconfigured" })
  end

  def perform(notification, mailer, action, params)
    return unless claim(notification)
    return stale!(notification) if stale?(notification)
    return demo_outage!(notification) if DemoOutage.active?(:messaging)

    begin
      raise ArgumentError, "gabarit inconnu" unless Notifier::MAILERS.fetch(mailer, []).include?(action)

      mail = I18n.with_locale(notification.locale) { mailer.constantize.with(params).public_send(action).message }
      mail.to = notification.recipient
      mail.cc = notification.cc_addresses if notification.cc_addresses.any? # V2 point 11 : un seul message, copie en Cc
      ref, transport = deliver(mail)
    rescue Seuil::Adapters::Messaging::Base::Unavailable
      notification.update!(status: "queued") # relance par retry_on
      raise
    rescue Seuil::Adapters::Messaging::Base::Rejected => e
      # Refus définitif du serveur (INT-03, Q-L2-12) : pas de relance ; le motif garde le code, jamais l'adresse.
      notification.update!(status: "failed", error: e.message.first(64))
      Seuil::Audit.record("notification.failed", actor: "messaging", subject: notification, after: { "reason" => "rejected" })
      return
    rescue StandardError => e
      notification.update!(status: "failed", error: e.class.name)
      Seuil::Audit.record("notification.failed", actor: "messaging", subject: notification, after: { "reason" => e.class.name.demodulize })
      return
    end
    attributes = { status: "sent", sent_at: Time.current, provider_ref: ref.id.to_s.first(255), error: nil }
    # Démonstration seulement (DemoMail) : l'e-mail tel que remis, chiffré, pour « Envois ».
    attributes[:demo_body] = DemoMail.dump(mail) if DemoMail.capture?(notification)
    notification.update!(attributes)
    after = { "template" => notification.template }
    after["transport"] = transport if transport
    Seuil::Audit.record("notification.sent", actor: "messaging", subject: notification, after: after)
  end

  CIRCUIT = "messaging"
  CIRCUIT_COOLDOWN = 60

  private

  # Principal, puis secours sur indisponibilité (ou circuit ouvert). Rend [référence, nom du secours ou nil]. Un refus
  # définitif (Rejected) du principal n'est jamais rejoué par le secours : l'adresse est en cause, pas le service.
  # Messagerie de L'ENTITÉ du job (surcharge par entité, Tenant#settings), pour l'appel comme pour la clé du
  # coupe-circuit (revue 97066a0, LOW) : la panne de la messagerie d'une entité n'ouvre jamais le circuit d'une autre.
  def deliver(mail)
    tenant = ActsAsTenant.current_tenant
    fallback = fallback_adapter(tenant)
    unavailable = [ Seuil::Adapters::Messaging::Base::Unavailable ]
    return [ Seuil::Adapters.for(:messaging, tenant: tenant).deliver(mail), nil ] if fallback.nil?

    Seuil::CircuitBreaker.call("#{CIRCUIT}:#{Seuil::Adapters.name_for(:messaging, tenant: tenant)}", errors: unavailable, cooldown: CIRCUIT_COOLDOWN,
                                        fallback: ->(_why) { [ fallback.deliver(mail), Seuil.config.dig(:adapters, :messaging_fallback).to_s ] }) do
      [ Seuil::Adapters.for(:messaging, tenant: tenant).deliver(mail), nil ]
    end
  end

  def fallback_adapter(tenant)
    name = Seuil.config.dig(:adapters, :messaging_fallback).presence
    return nil if name.nil? || name.to_s == Seuil::Adapters.name_for(:messaging, tenant: tenant)

    Seuil::Adapters.for(:messaging, name: name)
  end

  def stale?(notification)
    return true if TIME_SENSITIVE.include?(notification.template) && notification.created_at < STALE_AFTER.ago

    VISIT_BOUND.include?(notification.template) && notification.created_at < STALE_AFTER.ago &&
      notification.visit.present? && notification.visit.ends_at < Time.current
  end

  # Messagerie en panne SIMULÉE (démonstration, DemoOutage) : l'e-mail reste en attente, motif affiché dans « Envois »,
  # et se représente toutes les 30 s jusqu'au rétablissement ; jamais compté dans les relances d'une vraie panne.
  def demo_outage!(notification)
    notification.update!(status: "queued", error: DemoOutage::MESSAGING_ERROR)
    self.class.set(wait: DemoOutage::MESSAGING_POLL).perform_later(*arguments)
  end

  def stale!(notification)
    notification.update!(status: "failed", error: "périmé")
    Seuil::Audit.record("notification.failed", actor: "messaging", subject: notification, after: { "reason" => "stale" })
  end

  def claim(notification)
    notification.with_lock do
      next false unless notification.status == "queued"

      notification.update!(status: "sending", attempts: notification.attempts + 1)
    end
  end
end
