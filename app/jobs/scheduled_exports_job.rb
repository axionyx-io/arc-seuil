# frozen_string_literal: true

# Exports programmés (STA-06), chaque jour à 6 h : pour chaque entité active, sous sa portée, chaque export dû
# (hebdomadaire le lundi pour la semaine passée, mensuel le 1er pour le mois passé, ou en retard) part par e-mail sous
# forme de LIEN, à son destinataire s'il est actif et garde stats.read ; journalisé à chaque génération.
class ScheduledExportsJob < ApplicationJob
  tenant_optional!
  queue_as :default

  # Envoi anticipé, instance de démonstration SEULEMENT (simulation démo, consigne d'Axionyx du 27/11) : la dernière période
  # complète part aussitôt, par le même chemin que l'envoi du lundi (e-mail avec un lien), marquée « démonstration »,
  # sans dérégler le calendrier (la période n'est pas notée comme envoyée). Rend la notification, ou nil si le
  # destinataire ne peut plus la recevoir.
  def self.send_now!(export, tenant: ActsAsTenant.current_tenant, today: Date.current)
    raise ArgumentError, "hors démonstration" unless Seuil::Demo.simulations_allowed?

    new.send(:deliver, export, tenant, *export.last_period(today), demo: true)
  end

  def perform(today: Date.current)
    Tenant.active.find_each { |tenant| ActsAsTenant.with_tenant(tenant) { run_for(tenant, today) } }
  end

  private

  def run_for(tenant, today)
    ExportLink.where(expires_at: ...Time.current).delete_all # liens échus : plus rien à ouvrir, rien à garder
    ScheduledExport.includes(:user, :last_notification).find_each do |export|
      send_due(export, tenant, today)
    rescue StandardError => e # un export en panne n'arrête jamais les suivants (revue 36) ; journal sans donnée personnelle
      Rails.logger.error("[scheduled_exports] export #{export.public_id} : #{e.class}")
    end
  end

  def send_due(export, tenant, today)
    from, to = export.due_period(today)
    return if from.nil?

    deliver(export, tenant, from, to)
  end

  def deliver(export, tenant, from, to, demo: false)
    return unless export.user.active && AuthContext.new(export.user, tenant).can?(Seuil::Permissions::STATS_READ) && export.user.email.present?

    params = { scheduled_export: export, from: from.iso8601, to: to.iso8601 }
    params[:demo] = true if demo
    notification = Notifier.email(mailer: "AdminMailer", action: "scheduled_export", to: export.user.email, locale: tenant.default_locale,
                                  visit: nil, params: params)
    if demo
      export.update!(last_run_at: Time.current)
    else
      attempts = export.last_period_to == to ? export.period_attempts + 1 : 1
      export.update!(last_run_at: Time.current, last_period_to: to, last_notification: notification, period_attempts: attempts)
    end
    after = { "type" => "statistics", "format" => "csv", "scheduled" => export.frequency, "from" => from.iso8601, "to" => to.iso8601 }
    after["demo"] = true if demo
    Seuil::Audit.record("export.created", actor: "scheduled_export", subject: tenant, after: after)
    notification
  end
end
