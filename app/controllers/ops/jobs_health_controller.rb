# frozen_string_literal: true

module Ops
  # Supervision des files de tâches (DISP-06, Q-L3-15) pour une sonde externe : `GET /up/jobs` avec
  # `Authorization: Bearer <SEUIL_OPS_TOKEN>`. `/up` reste public et minimal ; cette route renvoie un JSON sans aucune
  # donnée personnelle ni d'entité : profondeur des files, âge de la plus ancienne tâche prête, échecs sur 24 h,
  # processus vivants, dernières exécutions des tâches de nuit (lues dans la base des files, jamais dans les tables
  # des entités). 503 dès qu'un seuil est franchi ; 404 tant que le jeton n'est pas configuré (route inactive).
  class JobsHealthController < ActionController::API
    HEARTBEAT_MAX = 5.minutes # au-delà, un processus Solid Queue est tenu pour arrêté
    OLDEST_READY_MAX = 15.minutes
    # Tâches périodiques dont la dernière exécution réussie est publiée (config/recurring.yml) et délai au-delà duquel
    # elle est en retard. Les tâches terminées sont gardées 24 h par Solid Queue : au-delà, l'exécution est « inconnue ».
    # TOUTE tâche de config/recurring.yml (production) y figure (spec/requests/health_spec.rb ; tri secu C5 du 14/11 :
    # rappels, alertes de dépassement, colis, exports programmés et invitations entrantes manquaient). Délai : environ
    # trois périodes. « En retard » est publié pour la sonde, sans changer le statut.
    RECURRING = {
      "StatisticsJob" => 26.hours, "RetentionPurgeJob" => 26.hours, "DirectorySyncJob" => 2.hours,
      "OidcMetadataRefreshJob" => 7.hours, "SsoMaintenanceJob" => 26.hours, "BadgeExpiryJob" => 30.minutes,
      "WifiPurgeJob" => 2.hours, "AutoCheckoutJob" => 30.minutes, "VisitReminderJob" => 45.minutes,
      "OverstayAlertJob" => 30.minutes, "NoShowJob" => 45.minutes, "RecurringVisitsJob" => 26.hours,
      "ParcelReminderJob" => 2.hours,
      # Livrées par STA-06 (tous les jours à 6 h) et INT-11 (toutes les 5 min), en cours d'intégration.
      "ScheduledExportsJob" => 26.hours, "InboundInvitationsJob" => 30.minutes,
      # Lot C (28/11) : remplissage des jetons de recherche (toutes les 5 min) et oubli des jetons de lien (toutes
      # les 15 min) ; ajoutés à la fusion (health_spec).
      "VisitorSearchTokensJob" => 15.minutes, "VisitLinkTokenSweepJob" => 45.minutes,
      # Point 18 de la V2 : versions de tablette programmées (chaque minute).
      "KioskReleaseTickJob" => 5.minutes,
      # Lot 3 de la V2 (g4) : vidéos de consignes détachées et plus citées, chaque nuit.
      "SafetyVideoSweepJob" => 26.hours
    }.freeze

    def show
      expected = ENV["SEUIL_OPS_TOKEN"].to_s
      return head(:not_found) if expected.empty?
      return head(:unauthorized) unless authorized?(expected)

      report = JobsHealth.report(now: Time.current, heartbeat_max: HEARTBEAT_MAX, oldest_ready_max: OLDEST_READY_MAX, recurring: RECURRING)
      response.headers["Cache-Control"] = "no-store"
      render json: report, status: report[:status] == "ok" ? :ok : :service_unavailable
    end

    private

    # Comparaison en temps constant sur les empreintes (longueurs égales).
    def authorized?(expected)
      given = request.authorization.to_s.delete_prefix("Bearer ").strip
      given.present? && ActiveSupport::SecurityUtils.secure_compare(Digest::SHA256.hexdigest(given), Digest::SHA256.hexdigest(expected))
    end
  end
end
